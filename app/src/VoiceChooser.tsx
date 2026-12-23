import { useEffect, useMemo, useRef, useState } from 'react';
import { AccessibilityInfo, Animated, Easing, Pressable, StyleSheet, View } from 'react-native';
import Svg, { Defs, LinearGradient, Path, Stop } from 'react-native-svg';

import { Graphite, Level, VoiceChoice } from './graphite';
import { Pill } from './Hearing';
import { Frost, Icon, Text, useFit, useLook } from './look';
import { lensLeft, lensRight, ring } from './shapes';
import { useSpeech } from './speech';
import { LEVELS, VoiceLevel } from './VoiceLevel';

const VOICES: { id: VoiceChoice; title: string; rest: number[] }[] = [
  // How each voice's bars stand when it's quiet.
  { id: 'female', title: 'Female', rest: [0.16, 0.34, 0.24, 0.52, 0.38, 0.6, 0.3, 0.42, 0.18] },
  { id: 'male', title: 'Male', rest: [0.2, 0.28, 0.42, 0.54, 0.62, 0.5, 0.4, 0.26, 0.16] },
];
const MIDDLE = 4;
const Line = Animated.createAnimatedComponent(Path);

// They start where the bridge meets the lens, so the light can leave and arrive there.
const RINGS = [ring(lensLeft, 164, 38.3), ring(lensRight, 0, 38.3)];
const RUN = 90;
const BRIDGE = 34;

type Playing = { voice: VoiceChoice; levels: number[] };

/** The glasses' two lenses are the two voices. The chosen one is lit, and its bars follow the real sound of the sample. */
export function VoiceChooser() {
  const l = useLook();
  const { s } = useFit();
  const [choice, setChoice] = useState<VoiceChoice>(() => Graphite.voice());
  const speech = useSpeech();
  // The lens can rest on a voice that isn't on the phone, to hear it. The glasses keep the one they have until then.
  const [level, setLevel] = useState<Level>(() => (['high', 'medium'] as const).find((v) => speech[v]?.state === 'loading') ?? speech.level);
  const [making, setMaking] = useState(false);
  const [playing, setPlaying] = useState<Playing>();
  const side = choice === 'female' ? 0 : 1;
  const busy = making || !!playing;
  // A download that finished changes the glasses' voice.
  const used = useRef(speech.level);
  useEffect(() => { if (used.current !== speech.level) { used.current = speech.level; setLevel(speech.level); } }, [speech.level]);

  // SVG lines can't use the native driver, so the light has its own value.
  const light = useRef(new Animated.Value(side)).current;
  const time = useRef(new Animated.Value(0)).current;
  const breath = useRef(new Animated.Value(0)).current;
  const still = useRef(false);

  useEffect(() => {
    let loop: Animated.CompositeAnimation | undefined;
    let gone = false;
    AccessibilityInfo.isReduceMotionEnabled().then((on) => {
      still.current = on;
      if (on || gone) return;
      const ease = Easing.inOut(Easing.sin);
      loop = Animated.loop(Animated.sequence([
        Animated.timing(breath, { toValue: 1, duration: 1500, easing: ease, useNativeDriver: true }),
        Animated.timing(breath, { toValue: 0, duration: 1500, easing: ease, useNativeDriver: true }),
      ]));
      loop.start();
    });
    return () => { gone = true; loop?.stop(); Graphite.stopPreview(); };
  }, [breath]);

  useEffect(() => {
    const a = Animated.timing(light, { toValue: side, duration: still.current ? 0 : 820, easing: Easing.bezier(0.45, 0, 0.15, 1), useNativeDriver: false });
    a.start();
    return () => a.stop();
  }, [light, side]);

  useEffect(() => {
    const heard = Graphite.addListener('voice', ({ voice, ms, levels }) => {
      setMaking(false);
      setPlaying(levels.length > 1 ? { voice, levels } : undefined);
      time.setValue(0);
      if (levels.length > 1) Animated.timing(time, { toValue: 1, duration: ms, easing: Easing.linear, useNativeDriver: true }).start();
    });
    return () => heard.remove();
  }, [time]);

  const listen = (v: VoiceChoice, how = level) => { setPlaying(undefined); setMaking(true); Graphite.previewVoice(v, how); };
  const stop = () => { setPlaying(undefined); setMaking(false); Graphite.stopPreview(); };
  const pick = (v: VoiceChoice) => {
    if (v !== choice) { setChoice(v); Graphite.setVoice(v); }
    listen(v);
  };

  const pickLevel = (v: Level) => {
    setLevel(v);
    if (v === 'low' || speech[v]?.state === 'ready') Graphite.setLevel(v);
    listen(choice, v);
  };
  const model = level === 'low' ? undefined : speech[level];
  const ready = level === 'low' || model?.state === 'ready';
  const about = LEVELS.find((v) => v.id === level)!;
  const now = LEVELS.find((v) => v.id === speech.level)!.title;
  const status = ready ? (model?.slow ? 'Heavy for this phone, so answers may pause.' : 'Your glasses use this voice.')
    : model?.state === 'loading' ? `Downloading, ${Math.floor(model.done * 100)}%. ${now} until then.`
    : model?.state === 'failed' ? model.problem ?? 'The download stopped.' : 'Not on this phone yet.';

  const w = 146 * s;
  const gap = 26 * s;
  const part = (from: number, to: number, a: number, b: number) => light.interpolate({ inputRange: [from, to], outputRange: [a, b], extrapolate: 'clamp' });
  return (
    <View style={{ alignItems: 'center', paddingTop: 6 }}>
      <View accessibilityRole="radiogroup" accessibilityLabel="Voice" style={{ flexDirection: 'row', gap }}>
        {VOICES.map((v, i) => (
          <Lens key={v.id} index={i} w={w} title={v.title} rest={v.rest} chosen={v.id === choice} making={making && v.id === choice}
            levels={playing?.voice === v.id ? playing.levels : undefined} time={time} breath={breath} onPress={() => pick(v.id)}
            offset={i === 0 ? part(0, 0.46, 0, RINGS[0].length) : part(0.54, 1, RINGS[1].length, 0)}
            shown={i === 0 ? part(0.44, 0.46, 1, 0) : part(0.54, 0.56, 0, 1)} />
        ))}
        <View pointerEvents="none" style={{ position: 'absolute', left: w - 2 * s, top: 24 * s, width: gap + 4 * s, height: 14 * s }}>
          <Svg width={gap + 4 * s} height={14 * s} viewBox="0 0 30 14" fill="none">
            <Path d="M1.5 11C8 3 22 3 28.5 11" stroke={l.line} strokeWidth={3} strokeLinecap="round" />
            <Line d="M1.5 11C8 3 22 3 28.5 11" stroke={l.ink} strokeWidth={3.2} strokeLinecap="round" strokeDasharray={[BRIDGE, BRIDGE * 3]}
              strokeOpacity={light.interpolate({ inputRange: [0.36, 0.42, 0.58, 0.64], outputRange: [0, 1, 1, 0], extrapolate: 'clamp' })}
              strokeDashoffset={part(0.38, 0.62, BRIDGE, -BRIDGE)} />
          </Svg>
        </View>
      </View>

      <View style={{ marginTop: 28 }}>
        <VoiceLevel level={level} onPick={pickLevel} ready={ready} done={model?.done ?? 0} levels={playing?.levels} time={time} />
      </View>
      <View accessibilityLiveRegion="polite" style={{ marginTop: 14, minHeight: 46, paddingHorizontal: 24, maxWidth: 366, alignItems: 'center' }}>
        <Text size={15} style={{ textAlign: 'center' }}>{about.says}</Text>
        <Text size={15} mute style={{ textAlign: 'center' }}>{status}</Text>
      </View>

      <View style={{ flexDirection: 'row', justifyContent: 'center', gap: 10, marginTop: 14 }}>
        <Pressable accessibilityRole="button" accessibilityLabel={busy ? 'Stop the preview' : `Preview the ${choice} voice`} onPress={busy ? stop : () => listen(choice)}
          hitSlop={6} style={({ pressed }) => ({ opacity: pressed ? 0.75 : 1, transform: [{ scale: pressed ? 0.97 : 1 }] })}>
          <Frost style={styles.preview}>
            <Icon name={busy ? 'stop' : 'play'} size={27} />
            <Text size={16} weight={500} maxFontSizeMultiplier={1.2}>{busy ? 'Stop' : 'Preview'}</Text>
          </Frost>
        </Pressable>
        {!ready && model && (model.state === 'loading'
          ? <Pill title="Cancel download" onPress={() => Graphite.stopSpeech(level)} />
          : <Pill title={model.state === 'failed' ? 'Try again' : `Download ${model.mb} MB`} onPress={() => Graphite.setLevel(level)} />)}
      </View>
    </View>
  );
}

type LensProps = {
  index: number; w: number; title: string; rest: number[]; chosen: boolean; making: boolean; levels?: number[];
  time: Animated.Value; breath: Animated.Value; onPress: () => void;
  offset: Animated.AnimatedInterpolation<number>; shown: Animated.AnimatedInterpolation<number>;
};
function Lens({ index, w, title, rest, chosen, making, levels, time, breath, onPress, offset, shown }: LensProps) {
  const l = useLook();
  const k = w / 164;
  const { d, length } = RINGS[index];
  const on = useRef(new Animated.Value(chosen ? 1 : 0)).current;
  const talk = useRef(new Animated.Value(0)).current;
  const press = useRef(new Animated.Value(1)).current;
  const wait = useRef(new Animated.Value(0)).current;
  const run = useRef(new Animated.Value(0)).current;

  useEffect(() => { Animated.spring(on, { toValue: chosen ? 1 : 0, delay: chosen ? 260 : 0, tension: 60, friction: 8, useNativeDriver: true }).start(); }, [on, chosen]);
  useEffect(() => { Animated.timing(talk, { toValue: levels ? 1 : 0, duration: levels ? 90 : 320, useNativeDriver: true }).start(); }, [talk, levels]);
  // The voice takes a moment to load the first time. A light runs around the lens if that is long enough to notice.
  useEffect(() => {
    if (!making) {
      const a = Animated.timing(wait, { toValue: 0, duration: 200, useNativeDriver: false });
      a.start();
      return () => a.stop();
    }
    run.setValue(0);
    const a = Animated.parallel([
      Animated.timing(wait, { toValue: 1, delay: 700, duration: 260, useNativeDriver: false }),
      Animated.loop(Animated.timing(run, { toValue: 1, duration: 1300, easing: Easing.linear, useNativeDriver: false })),
    ]);
    a.start();
    return () => a.stop();
  }, [making, wait, run]);

  // Sound starts at the middle bar and spreads to the sides.
  const bars = useMemo(() => rest.map((quiet, b) => {
    const away = Math.abs(b - MIDDLE);
    const breathing = breath.interpolate({ inputRange: [0, 1], outputRange: b % 2 ? [quiet, quiet * 0.72] : [quiet * 0.78, quiet] });
    const calm = Animated.multiply(breathing, talk.interpolate({ inputRange: [0, 1], outputRange: [1, 0] }));
    const last = (levels?.length ?? 2) - 1;
    const sound = time.interpolate({
      inputRange: levels ? levels.map((_, f) => f / last) : [0, 1],
      outputRange: levels ? levels.map((_, f) => 0.06 + 0.94 * (levels[f - away] ?? 0) ** 1.5 * (1 - away * 0.13)) : [0, 0],
    });
    return Animated.add(0.09, Animated.multiply(on, Animated.add(calm, Animated.multiply(talk, sound))));
  }), [rest, levels, breath, talk, time, on]);

  const squeeze = (to: number) => Animated.spring(press, { toValue: to, tension: 220, friction: 12, useNativeDriver: true }).start();
  return (
    <Pressable accessibilityRole="radio" accessibilityState={{ checked: chosen, busy: making }} accessibilityLabel={title} accessibilityHint="Chooses this voice and plays a sample"
      onPress={onPress} onPressIn={() => squeeze(0.955)} onPressOut={() => squeeze(1)} style={{ width: w, alignItems: 'center' }}>
      <Animated.View style={{ width: w, height: 125.2 * k, alignItems: 'center', justifyContent: 'center', transform: [{ scale: press }] }}>
        <Svg width={170 * k} height={131.2 * k} viewBox="-3 -3 170 131.2" fill="none" style={{ position: 'absolute', left: -3 * k, top: -3 * k }}>
          <Defs>
            <LinearGradient id={`glass${index}`} x1="0" y1="0" x2="0.5" y2="1">
              <Stop offset="0" stopColor={l.badge} stopOpacity={l.dark ? 0.75 : 0.6} />
              <Stop offset="0.7" stopColor={l.solid} stopOpacity={1} />
            </LinearGradient>
          </Defs>
          <Path d={d} fill={`url(#glass${index})`} stroke={l.line} strokeWidth={3} />
          <Line d={d} stroke={l.ink} strokeWidth={3.5} strokeLinecap="round" strokeDasharray={[length, length]} strokeDashoffset={offset}
            strokeOpacity={Animated.multiply(shown, wait.interpolate({ inputRange: [0, 1], outputRange: [1, 0.2] }))} />
          <Line d={d} stroke={l.ink} strokeWidth={3.5} strokeLinecap="round" strokeDasharray={[RUN, length - RUN]} strokeOpacity={wait}
            strokeDashoffset={run.interpolate({ inputRange: [0, 1], outputRange: [0, -length] })} />
        </Svg>
        <View style={{ flexDirection: 'row', alignItems: 'center', gap: 5 * k }}>
          {bars.map((scaleY, b) => (
            <Animated.View key={b} style={{
              width: 4.5 * k, height: 70 * k, borderRadius: 2.25 * k, backgroundColor: l.ink,
              opacity: on.interpolate({ inputRange: [0, 1], outputRange: [0.38, 1], extrapolate: 'clamp' }), transform: [{ scaleY }],
            }} />
          ))}
        </View>
      </Animated.View>
      <Text size={16} weight={500} mute={!chosen} maxFontSizeMultiplier={1.3} style={{ marginTop: 10 }}>{title}</Text>
    </Pressable>
  );
}

const styles = StyleSheet.create({
  preview: { height: 46, minWidth: 132, borderRadius: 23, paddingLeft: 12, paddingRight: 20, flexDirection: 'row', alignItems: 'center', justifyContent: 'center', gap: 4 },
});
