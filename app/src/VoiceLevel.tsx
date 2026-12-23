import { useEffect, useMemo, useRef } from 'react';
import { Animated, Easing, PanResponder, Pressable, StyleSheet, View } from 'react-native';
import Svg, { Path } from 'react-native-svg';

import { Level } from './graphite';
import { Text, useFit, useLook } from './look';
import { lensLeft, ring } from './shapes';

export const LEVELS: { id: Level; title: string; says: string }[] = [
  { id: 'low', title: 'Quick', says: 'Answers right away. A little robotic.' },
  { id: 'medium', title: 'Smooth', says: 'Clear and pleasant, after a short wait.' },
  { id: 'high', title: 'Lifelike', says: 'Like a real person, after a longer wait.' },
];
const spot = (v: Level) => LEVELS.findIndex((x) => x.id === v) / 2;

const W = 342;
const H = 96;
const MID = H / 2;
const THIRD = W / 3;
// One line of sound. From left to right the same voice is drawn with more and more detail.
const voice = (x: number) => 0.5 + 0.24 * Math.sin(x / 13) + 0.16 * Math.sin(x / 5.3 + 1) + 0.1 * Math.sin(x / 31 + 2);
const PENS = [{ step: 16.5, pen: 9, bars: 5 }, { step: 9.4, pen: 4.4, bars: 10 }, { step: 4.5, pen: 2, bars: 22 }];
const COARSE = [0.42, 0.8, 0.6, 1, 0.42];
const SOUND = PENS.map(({ step, pen, bars }, z) => {
  const from = z * THIRD + (THIRD - (bars - 1) * step) / 2;
  const d = Array.from({ length: bars }, (_, i) => {
    const x = from + i * step;
    const tall = 27 * (z ? voice(x) : COARSE[i]) - pen / 2;
    return `M${x.toFixed(1)} ${(MID - tall).toFixed(1)}V${(MID + tall).toFixed(1)}`;
  }).join('');
  return { d, pen };
});
const LENS = 122;
const K = LENS / 164;
const TALL = 125.2 * K;
const TOP = (H - TALL) / 2;
const RIM = ring(lensLeft, 82, 0);
const Line = Animated.createAnimatedComponent(Path);

/** How good the voice is: a lens slides along one line of sound, and what is under it is what you get. Its rim fills up while that voice downloads. */
export function VoiceLevel({ level, onPick, ready, done, levels, time }: {
  level: Level; onPick: (v: Level) => void; ready: boolean; done: number; levels?: number[]; time: Animated.Value;
}) {
  const l = useLook();
  const { s } = useFit();
  const at = useRef(new Animated.Value(spot(level))).current;
  const held = useRef(new Animated.Value(0)).current;
  const lit = useRef(new Animated.Value(ready ? 1 : 0)).current;
  const talk = useRef(new Animated.Value(0)).current;
  const rim = useRef(new Animated.Value(ready ? 1 : done)).current;
  const place = useRef(spot(level));

  useEffect(() => {
    place.current = spot(level);
    Animated.spring(at, { toValue: spot(level), tension: 70, friction: 11, useNativeDriver: true }).start();
  }, [at, level]);
  useEffect(() => { Animated.timing(lit, { toValue: ready ? 1 : 0, duration: 420, useNativeDriver: true }).start(); }, [lit, ready]);
  useEffect(() => { Animated.timing(talk, { toValue: levels ? 1 : 0, duration: levels ? 90 : 320, useNativeDriver: true }).start(); }, [talk, levels]);
  useEffect(() => {
    const a = Animated.timing(rim, { toValue: ready ? 1 : done, duration: 520, easing: Easing.out(Easing.quad), useNativeDriver: false });
    a.start();
    return () => a.stop();
  }, [rim, ready, done]);

  const pick = useRef(onPick);
  pick.current = onPick;
  const hand = useMemo(() => {
    let from = 0;
    const hold = (on: boolean) => Animated.spring(held, { toValue: on ? 1 : 0, tension: 180, friction: 11, useNativeDriver: true }).start();
    const drop = (v = 0) => {
      hold(false);
      const to = Math.max(0, Math.min(2, Math.round((place.current + v * 0.18) * 2)));
      place.current = to / 2;
      Animated.spring(at, { toValue: to / 2, tension: 70, friction: 11, useNativeDriver: true }).start();
      pick.current(LEVELS[to].id);
    };
    return PanResponder.create({
      onMoveShouldSetPanResponder: (_, g) => Math.abs(g.dx) > 6 && Math.abs(g.dx) > Math.abs(g.dy) * 1.2,
      onPanResponderGrant: () => { hold(true); from = place.current; at.stopAnimation(); },
      onPanResponderMove: (_, g) => { place.current = Math.max(0, Math.min(1, from + g.dx / (2 * THIRD * s))); at.setValue(place.current); },
      onPanResponderTerminationRequest: () => false,
      onPanResponderRelease: (_, g) => drop(g.vx),
      onPanResponderTerminate: () => drop(),
    });
  }, [at, held, s]);

  const left = (THIRD - LENS) / 2;
  const slide = (sign: 1 | -1) => at.interpolate({ inputRange: [0, 1], outputRange: [sign * left * s, sign * (left + 2 * THIRD) * s] });
  // The sound under the lens moves with the sample.
  const last = (levels?.length ?? 2) - 1;
  const loud = time.interpolate({ inputRange: levels ? levels.map((_, f) => f / last) : [0, 1], outputRange: levels ? levels.map((v) => 0.3 + 1.05 * v ** 1.4) : [1, 1] });
  const swing = Animated.add(Animated.multiply(talk, loud), Animated.multiply(talk.interpolate({ inputRange: [0, 1], outputRange: [1, 0] }), 1.16));
  const sound = (color: string) => (
    <Svg width={W * s} height={H * s} viewBox={`0 0 ${W} ${H}`} fill="none">
      {SOUND.map((p, i) => <Path key={i} d={p.d} stroke={color} strokeWidth={p.pen} strokeLinecap="round" />)}
    </Svg>
  );
  return (
    <View accessibilityRole="radiogroup" accessibilityLabel="Voice quality" {...hand.panHandlers} style={{ alignSelf: 'center', width: W * s }}>
      <View style={{ height: H * s }}>
        <View style={{ position: 'absolute', opacity: l.dark ? 0.75 : 1 }}>{sound(l.badge)}</View>
        <Animated.View pointerEvents="none" style={{
          position: 'absolute', left: 0, top: TOP * s, width: LENS * s, height: TALL * s,
          transform: [{ translateX: slide(1) }, { scale: held.interpolate({ inputRange: [0, 1], outputRange: [1, 1.06] }) }],
        }}>
          {/* The lens's own glass hides the quiet line, and shows the bright one in the same place. */}
          <Svg width={LENS * s} height={TALL * s} viewBox="0 0 164 125.2" style={{ position: 'absolute' }}><Path d={lensLeft} fill={l.solid} /></Svg>
          <View style={{ position: 'absolute', left: 5 * s, right: 5 * s, top: 0, bottom: 0, borderRadius: 34 * s, overflow: 'hidden' }}>
            <Animated.View style={{
              position: 'absolute', left: -5 * s, top: -TOP * s, width: W * s, height: H * s, opacity: lit.interpolate({ inputRange: [0, 1], outputRange: [0.5, 1] }),
              transform: [{ translateX: slide(-1) }, { scaleY: swing }],
            }}>{sound(l.ink)}</Animated.View>
          </View>
          <Svg width={(LENS + 6 * K) * s} height={(TALL + 6 * K) * s} viewBox="-3 -3 170 131.2" fill="none" style={{ position: 'absolute', left: -3 * K * s, top: -3 * K * s }}>
            <Path d={lensLeft} stroke={l.badge} strokeWidth={3.4} />
            <Line d={RIM.d} stroke={l.ink} strokeWidth={4} strokeLinecap="round" strokeDasharray={[RIM.length, RIM.length]}
              strokeOpacity={rim.interpolate({ inputRange: [0, 0.004], outputRange: [0, 1], extrapolate: 'clamp' })}
              strokeDashoffset={rim.interpolate({ inputRange: [0, 1], outputRange: [RIM.length, 0] })} />
          </Svg>
        </Animated.View>
      </View>
      <View style={{ height: 34, flexDirection: 'row', alignItems: 'flex-end' }}>
        {LEVELS.map((v) => (
          <Text key={v.id} accessible={false} importantForAccessibility="no" size={16} weight={500} mute={v.id !== level} maxFontSizeMultiplier={1.2} style={{ flex: 1, textAlign: 'center' }}>{v.title}</Text>
        ))}
      </View>
      <View style={[StyleSheet.absoluteFill, { flexDirection: 'row' }]}>
        {LEVELS.map((v) => (
          <Pressable key={v.id} accessibilityRole="radio" accessibilityState={{ checked: v.id === level }} accessibilityLabel={v.title} accessibilityHint={v.says} onPress={() => onPick(v.id)} style={{ flex: 1 }} />
        ))}
      </View>
    </View>
  );
}
