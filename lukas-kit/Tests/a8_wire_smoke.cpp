// Run against the same Graphite-A8 source tree as the firmware ZIP.
#define GRAPHITE_BENCH_AUTOPLAY 1
#define main old_harness_main
#include "harness.cpp"
#undef main

int main(int argc,char** argv) {
 assert(argc==2);
 std::ifstream frames(argv[1],std::ios::binary);
 assert(frames.good());
 setup();link4(185);
 turn=21;
 sw=LOW;spin(290);assert(stage==RECORD);
 sw=HIGH;spin(50);assert(stage==UPLOAD && requested && turn==22);
 Frame ack;ack.make(ACCEPT,turn,count4,0);inject(ack);assert(stage==WAITING);
 Frame audio,last;int count=0;
 while(frames.read((char*)audio.b,N)){
  assert(audio.valid(turn)&&audio.b[1]==ANSWER);
  inject(audio);if(!count)inject(audio);
  last=audio;
  delay(10);++count;
 }
 assert(frames.eof()&&frames.gcount()==0&&count==166);
 spin(220);
 assert(writes==174 && peak>0 && peak<=2048);
 wipe();
 int before=writes;
 inject(last);spin(20);
 assert(writes==before);wipe();
 printf("PASS 166 real Swift-coded frames reached patched A8 virtual I2S; no second tap; late final frame ignored\n");
}
