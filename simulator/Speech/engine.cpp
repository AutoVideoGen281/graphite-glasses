// Runs the speech models for the Mac pretend glasses, in its own process so its memory goes when the window's mode changes.
// One request per line, fields split by tabs. Each gets one line back.
//   load <model>                            -> loaded <model> <ms>
//   hear <id> <model> <wav>                 -> heard <id> <ms> <text>
//   say  <id> <model> <voice> <wav> <text>  -> said <id> <ms> <ms of sound>
//   drop <model>                            -> dropped <model>
// Anything that fails: failed <id or model> <why>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <iostream>
#include <map>
#include <sstream>
#include <string>
#include <vector>
#include "c-api.h"
#ifdef WHISPER
#include "whisper.h"
#endif

using Clock = std::chrono::steady_clock;
static int since(Clock::time_point t) { return (int)std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now() - t).count(); }
static std::string root, speech;
static const int THREADS = 4;

static std::map<std::string, const SherpaOnnxOfflineRecognizer *> hearers;
#ifdef WHISPER
static std::map<std::string, whisper_context *> whispers;
#endif
static std::map<std::string, const SherpaOnnxOfflineTts *> talkers;

static void out(const std::string &line) { fputs((line + "\n").c_str(), stdout); fflush(stdout); }
static bool talks(const std::string &m) { return m.rfind("piper-", 0) == 0 || m.rfind("kokoro", 0) == 0 || m == "kitten" || m == "supertonic"; }

static bool load(const std::string &m) {
  if (hearers.count(m) || talkers.count(m)) return true;
#ifdef WHISPER
  if (whispers.count(m)) return true;
  if (m.rfind("whisper-", 0) == 0) {
    auto p = whisper_context_default_params();
    p.use_gpu = false;
    auto *w = whisper_init_from_file_with_params((root + "/models/ggml-" + m.substr(8) + ".en-q5_1.bin").c_str(), p);
    if (w) whispers[m] = w;
    return w;
  }
#else
  if (m.rfind("whisper-", 0) == 0) return false;
#endif
  if (talks(m)) {
    SherpaOnnxOfflineTtsConfig c;
    memset(&c, 0, sizeof c);
    std::vector<std::string> keep;
    keep.reserve(16);  // so the pointers below stay put
    auto at = [&](const std::string &p) { keep.push_back(p); return keep.back().c_str(); };
    std::string d = speech + "/" + (m == "kokoro-small" ? "kokoro" : m);
    if (m.rfind("piper-", 0) == 0) {
      std::string all = root + "/assets/piper", one = all + "/" + m.substr(6);
      auto &v = c.model.vits;
      v.model = at(one + "/model.onnx"); v.tokens = at(one + "/tokens.txt"); v.data_dir = at(all + "/espeak-ng-data");
      v.noise_scale = 0.667f; v.noise_scale_w = 0.8f; v.length_scale = 1;
    } else if (m == "kitten") {
      auto &k = c.model.kitten;
      k.model = at(d + "/model.onnx"); k.voices = at(d + "/voices.bin"); k.tokens = at(d + "/tokens.txt"); k.data_dir = at(d + "/espeak-ng-data"); k.length_scale = 1;
    } else if (m == "supertonic") {
      auto &s = c.model.supertonic;
      s.duration_predictor = at(d + "/duration_predictor.int8.onnx"); s.text_encoder = at(d + "/text_encoder.int8.onnx"); s.vector_estimator = at(d + "/vector_estimator.int8.onnx");
      s.vocoder = at(d + "/vocoder.int8.onnx"); s.tts_json = at(d + "/tts.json"); s.unicode_indexer = at(d + "/unicode_indexer.bin"); s.voice_style = at(d + "/voice.bin");
    } else {
      auto &k = c.model.kokoro;
      k.model = at(d + (m == "kokoro" ? "/model.full.onnx" : "/model.int8.onnx")); k.voices = at(d + "/voices.bin"); k.tokens = at(d + "/tokens.txt");
      k.data_dir = at(d + "/espeak-ng-data"); k.lexicon = at(d + "/lexicon-us-en.txt"); k.length_scale = 1;
    }
    c.model.num_threads = THREADS;
    c.model.provider = "cpu";
    c.max_num_sentences = 1;
    auto *t = SherpaOnnxCreateOfflineTts(&c);
    if (t) talkers[m] = t;
    return t;
  }
  SherpaOnnxOfflineRecognizerConfig c;
  memset(&c, 0, sizeof c);
  std::string d = speech + "/" + m, a, b, j, k = d + "/tokens.txt";
  c.feat_config.sample_rate = 16000;
  c.feat_config.feature_dim = 80;
  c.decoding_method = "greedy_search";
  c.model_config.tokens = k.c_str();
  c.model_config.num_threads = THREADS;
  c.model_config.provider = "cpu";
  if (m == "moonshine") {
    a = d + "/encoder_model.ort"; b = d + "/decoder_model_merged.ort";
    c.model_config.moonshine.encoder = a.c_str();
    c.model_config.moonshine.merged_decoder = b.c_str();
  } else {
    a = d + "/encoder.int8.onnx"; b = d + "/decoder.int8.onnx"; j = d + "/joiner.int8.onnx";
    c.model_config.transducer = {a.c_str(), b.c_str(), j.c_str()};
    c.model_config.model_type = "nemo_transducer";
  }
  auto *r = SherpaOnnxCreateOfflineRecognizer(&c);
  if (r) hearers[m] = r;
  return r;
}

static void drop(const std::string &m) {
#ifdef WHISPER
  if (whispers.count(m)) { whisper_free(whispers[m]); whispers.erase(m); }
#endif
  if (hearers.count(m)) { SherpaOnnxDestroyOfflineRecognizer(hearers[m]); hearers.erase(m); }
  if (talkers.count(m)) { SherpaOnnxDestroyOfflineTts(talkers[m]); talkers.erase(m); }
}

#ifdef WHISPER
/// The same settings the phones used.
static std::string whisperText(whisper_context *w, const float *s, int n) {
  auto q = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
  q.language = "en";
  q.no_timestamps = q.no_context = q.single_segment = true;
  q.print_progress = q.print_realtime = q.print_timestamps = false;
  q.n_threads = THREADS;
  int steps = (int)((n / 16000.0 + 2) * 50);
  q.audio_ctx = steps < 1500 ? (steps + 63) / 64 * 64 : 0;
  q.max_tokens = (int)(n / 16000.0 * 6 + 8);
  std::string x;
  if (whisper_full(w, q, s, n) == 0) for (int i = 0; i < whisper_full_n_segments(w); i++) x += whisper_full_get_segment_text(w, i);
  return x;
}
#endif

static std::string clean(std::string s) {
  for (auto &c : s) if (c == '\n' || c == '\t' || c == '\r') c = ' ';
  return s;
}

int main(int argc, char **argv) {
  if (argc < 2) { fprintf(stderr, "Usage: speech-engine <app/modules/graphite/vendor>\n"); return 1; }
  root = argv[1];
  speech = root + "/lab";
  std::string line;
  while (std::getline(std::cin, line)) {
    std::vector<std::string> f;
    std::stringstream in(line);
    for (std::string x; std::getline(in, x, '\t');) f.push_back(x);
    if (f.size() < 2) continue;
    auto t = Clock::now();
    if (f[0] == "load") {
      out(load(f[1]) ? "loaded\t" + f[1] + "\t" + std::to_string(since(t)) : "failed\t" + f[1] + "\tThe model didn't load");
    } else if (f[0] == "drop") {
      drop(f[1]);
      out("dropped\t" + f[1]);
    } else if (f[0] == "hear" && f.size() >= 4) {
      if (!load(f[2])) { out("failed\t" + f[1] + "\tThe model didn't load"); continue; }
      auto *w = SherpaOnnxReadWave(f[3].c_str());
      if (!w) { out("failed\t" + f[1] + "\tNo sound"); continue; }
      t = Clock::now();
      std::string text;
#ifdef WHISPER
      if (whispers.count(f[2])) text = whisperText(whispers[f[2]], w->samples, w->num_samples);
      else
#endif
      {
        auto *r = hearers[f[2]];
        auto *s = SherpaOnnxCreateOfflineStream(r);
        SherpaOnnxAcceptWaveformOffline(s, w->sample_rate, w->samples, w->num_samples);
        SherpaOnnxDecodeOfflineStream(r, s);
        auto *res = SherpaOnnxGetOfflineStreamResult(s);
        if (res && res->text) text = res->text;
        SherpaOnnxDestroyOfflineRecognizerResult(res);
        SherpaOnnxDestroyOfflineStream(s);
      }
      out("heard\t" + f[1] + "\t" + std::to_string(since(t)) + "\t" + clean(text));
      SherpaOnnxFreeWave(w);
    } else if (f[0] == "say" && f.size() >= 6) {
      if (!load(f[2])) { out("failed\t" + f[1] + "\tThe model didn't load"); continue; }
      t = Clock::now();
      SherpaOnnxGenerationConfig g;
      memset(&g, 0, sizeof g);
      g.sid = atoi(f[3].c_str());
      g.speed = f[2] == "supertonic" ? 1.05f : 1.0f;
      g.silence_scale = 0.2f;
      if (f[2] == "supertonic") { g.num_steps = 8; g.extra = "{\"lang\": \"en\"}"; }
      auto *a = SherpaOnnxOfflineTtsGenerateWithConfig(talkers[f[2]], f[5].c_str(), &g, nullptr, nullptr);
      int took = since(t);
      if (!a || a->n == 0 || !SherpaOnnxWriteWave(a->samples, a->n, a->sample_rate, f[4].c_str())) out("failed\t" + f[1] + "\tNo sound was made");
      else out("said\t" + f[1] + "\t" + std::to_string(took) + "\t" + std::to_string((long)a->n * 1000 / a->sample_rate));
      if (a) SherpaOnnxDestroyOfflineTtsGeneratedAudio(a);
    }
  }
}
