import { ComponentRef, useEffect, useMemo, useRef, useState } from 'react';
import { AccessibilityInfo, Animated, Easing, PanResponder, Pressable, StyleSheet, View } from 'react-native';
import Svg, { Defs, Path, RadialGradient, Rect, Stop } from 'react-native-svg';

import { Choice, Graphite } from './graphite';
import { spreadLook, Text, useFit, useLook } from './look';

const STOPS: { id: Choice; title: string }[] = [{ id: 'dark', title: 'Dark' }, { id: 'system', title: 'Same as phone' }, { id: 'light', title: 'Light' }];
const spot = (c: Choice) => STOPS.findIndex((x) => x.id === c) / 2;

// The light's path, drawn 342 wide: the top of an oval, from the moon on the left to the sun on the right.
const W = 342;
const H = 164;
const where = (at: number) => {
  const a = ((152 - 124 * at) * Math.PI) / 180;
  return { x: W / 2 + 138 * Math.cos(a), y: 172 - 106 * Math.sin(a) };
};
const POINTS = Array.from({ length: 25 }, (_, i) => i / 24);
const TRACK = `M${POINTS.map((t) => { const p = where(t); return `${p.x.toFixed(1)} ${p.y.toFixed(1)}`; }).join('L')}`;

/** How much of the disc is lit, like the moon's phases: a crescent, a half, then all of it. */
const R = 27;
const phase = (k: number) => {
  const c = 0.5523 * R;
  const n = (...v: number[]) => v.map((x) => x.toFixed(2)).join(' ');
  return `M${n(0, -R)}C${n(-c, -R, -R, -c, -R, 0)}C${n(-R, c, -c, R, 0, R)}C${n(k * c, R, k * R, c, k * R, 0)}C${n(k * R, -c, k * c, -R, 0, -R)}Z`;
};
const STARS = [[18, 58, 1.6], [46, 22, 2.2], [84, 66, 1.4], [98, 14, 1.6], [132, 34, 1.3], [122, 104, 1.8], [150, 132, 1.3], [12, 100, 1.2]];
const Lit = Animated.createAnimatedComponent(Path);

/** Light and dark, as one light that crosses the sky. It is dragged or tapped, and the new colour spreads from it. */
export function DayArc({ onPick }: { onPick: (c: Choice) => void }) {
  const l = useLook();
  const { s } = useFit();
  const [choice, setChoice] = useState<Choice>(() => Graphite.look());
  // An SVG line can't use the native driver, so the shape of the light has its own value.
  const at = useRef(new Animated.Value(spot(choice))).current;
  const shape = useRef(new Animated.Value(spot(choice))).current;
  const held = useRef(new Animated.Value(0)).current;
  const slow = useRef(new Animated.Value(0)).current;
  const sky = useRef<ComponentRef<typeof View>>(null);
  const still = useRef(false);
  const place = useRef(spot(choice));
  const now = useRef(choice);

  useEffect(() => {
    let loop: Animated.CompositeAnimation | undefined;
    let gone = false;
    AccessibilityInfo.isReduceMotionEnabled().then((on) => {
      still.current = on;
      if (on || gone) return;
      loop = Animated.loop(Animated.timing(slow, { toValue: 1, duration: 9000, easing: Easing.linear, useNativeDriver: true }));
      loop.start();
    });
    return () => { gone = true; loop?.stop(); };
  }, [slow]);

  const settle = (c: Choice) => {
    const to = spot(c);
    const far = Math.abs(to - place.current);
    place.current = to;
    const how = { toValue: to, duration: still.current ? 0 : 240 + 420 * far, easing: Easing.bezier(0.4, 0, 0.15, 1) };
    Animated.parallel([Animated.timing(at, { ...how, useNativeDriver: true }), Animated.timing(shape, { ...how, useNativeDriver: false })]).start();
    if (c === now.current) return;
    now.current = c;
    setChoice(c);
    Graphite.setLook(c);
    const go = () => sky.current?.measureInWindow((x, y) => { if (now.current === c) spreadLook(c, x + where(to).x * s, y + where(to).y * s, () => onPick(c)); });
    // The colour leaves when the light has almost arrived.
    setTimeout(go, still.current ? 0 : how.duration * 0.6);
  };
  const latest = useRef(settle);
  latest.current = settle;

  const hand = useMemo(() => {
    let from = 0;
    const hold = (on: boolean) => Animated.spring(held, { toValue: on ? 1 : 0, tension: 180, friction: 11, useNativeDriver: true }).start();
    const drop = (v = 0) => { hold(false); latest.current(STOPS[Math.max(0, Math.min(2, Math.round((place.current + v * 0.18) * 2)))].id); };
    return PanResponder.create({
      onMoveShouldSetPanResponder: (_, g) => Math.abs(g.dx) > 6 && Math.abs(g.dx) > Math.abs(g.dy) * 1.2,
      onPanResponderGrant: () => { hold(true); from = place.current; at.stopAnimation(); shape.stopAnimation(); },
      onPanResponderMove: (_, g) => {
        place.current = Math.max(0, Math.min(1, from + g.dx / (244 * s)));
        at.setValue(place.current);
        shape.setValue(place.current);
      },
      onPanResponderTerminationRequest: () => false,
      onPanResponderRelease: (_, g) => drop(g.vx),
      onPanResponderTerminate: () => drop(),
    });
  }, [at, held, s, shape]);

  const path = { inputRange: POINTS, extrapolate: 'clamp' as const };
  const along = (inputRange: number[], outputRange: number[] | string[]) => at.interpolate({ inputRange, outputRange: outputRange as number[], extrapolate: 'clamp' });
  const middle = [StyleSheet.absoluteFill, { alignItems: 'center' as const, justifyContent: 'center' as const }];
  const size = 200 * s;
  return (
    <View accessibilityRole="radiogroup" accessibilityLabel="Appearance" {...hand.panHandlers} style={{ alignSelf: 'center', width: W * s }}>
      <View ref={sky} collapsable={false} style={{ height: H * s }}>
        <Animated.View style={[StyleSheet.absoluteFill, { opacity: along([0, 0.42], [1, 0]) }]}>
          {STARS.map(([x, y, r], i) => (
            <Animated.View key={i} style={{
              position: 'absolute', left: (x - r) * s, top: (y - r) * s, width: 2 * r * s, height: 2 * r * s, borderRadius: r * s, backgroundColor: l.ink,
              opacity: slow.interpolate({ inputRange: [0, 0.2, 0.4, 0.6, 0.8, 1], outputRange: i % 2 ? [0.75, 0.25, 0.7, 0.4, 0.8, 0.75] : [0.35, 0.8, 0.3, 0.75, 0.2, 0.35] }),
            }} />
          ))}
        </Animated.View>
        <Svg width={W * s} height={H * s} viewBox={`0 0 ${W} ${H}`} fill="none" style={{ position: 'absolute' }}>
          <Path d={TRACK} stroke={l.line} strokeWidth={2} strokeLinecap="round" />
        </Svg>
        {STOPS.map((c) => {
          const p = where(spot(c.id));
          return <View key={c.id} style={{ position: 'absolute', left: (p.x - 4) * s, top: (p.y - 4) * s, width: 8 * s, height: 8 * s, borderRadius: 4 * s, backgroundColor: l.badge }} />;
        })}

        <Animated.View pointerEvents="none" style={{
          position: 'absolute', left: -size / 2, top: -size / 2, width: size, height: size,
          transform: [
            { translateX: at.interpolate({ ...path, outputRange: POINTS.map((t) => where(t).x * s) }) }, { translateY: at.interpolate({ ...path, outputRange: POINTS.map((t) => where(t).y * s) }) },
            { scale: held.interpolate({ inputRange: [0, 1], outputRange: [1, 1.12] }) },
          ],
        }}>
          <Animated.View style={[StyleSheet.absoluteFill, { opacity: along([0, 0.5, 1], [0.55, 0.6, 1]) }]}>
            <Svg width={size} height={size} viewBox="0 0 200 200">
              <Defs>
                <RadialGradient id="glow" cx="100" cy="100" r="100" gradientUnits="userSpaceOnUse">
                  <Stop offset="0.2" stopColor={l.ink} stopOpacity={l.dark ? 0.26 : 0.13} />
                  <Stop offset="0.55" stopColor={l.ink} stopOpacity={l.dark ? 0.07 : 0.035} />
                  <Stop offset="1" stopColor={l.ink} stopOpacity={0} />
                </RadialGradient>
              </Defs>
              <Rect width={200} height={200} fill="url(#glow)" />
            </Svg>
          </Animated.View>
          {/* Eight rays, so an eighth of a turn looks the same again. */}
          <Animated.View style={[middle, { opacity: along([0.62, 0.9], [0, 1]), transform: [
            { scale: along([0.6, 1], [0.55, 1]) }, { rotate: along([0.5, 1], ['-70deg', '0deg']) }, { rotate: slow.interpolate({ inputRange: [0, 1], outputRange: ['0deg', '45deg'] }) },
          ] }]}>
            <Svg width={size} height={size} viewBox="-100 -100 200 200">
              <Path d={Array.from({ length: 8 }, (_, i) => { const a = (i * Math.PI) / 4; return `M${(37 * Math.cos(a)).toFixed(2)} ${(37 * Math.sin(a)).toFixed(2)}L${(43 * Math.cos(a)).toFixed(2)} ${(43 * Math.sin(a)).toFixed(2)}`; }).join('')}
                stroke={l.ink} strokeWidth={4} strokeLinecap="round" />
            </Svg>
          </Animated.View>
          <Animated.View style={[middle, { transform: [{ rotate: along([0, 0.5, 1], ['-28deg', '0deg', '30deg']) }] }]}>
            <Svg width={size} height={size} viewBox="-100 -100 200 200" fill="none">
              <Path d={phase(1)} fill={l.bg} stroke={l.bg} strokeWidth={8} />
              {/* The lit side is white in both looks. */}
              <Path d={phase(1)} fill={l.dark ? l.solid : l.ink} />
              <Lit d={shape.interpolate({ inputRange: [0, 0.5, 1], outputRange: [phase(-0.42), phase(0), phase(1)] })} fill={l.dark ? l.ink : l.bg} />
              {!l.dark && <Path d={phase(1)} stroke={l.ink} strokeWidth={3.5} />}
            </Svg>
          </Animated.View>
        </Animated.View>
      </View>
      <View style={{ height: 42 }}>
        {STOPS.map((c) => (
          <Text key={c.id} accessible={false} importantForAccessibility="no" size={16} weight={500} mute={c.id !== choice} maxFontSizeMultiplier={1.2}
            style={{ position: 'absolute', top: 12, width: 130 * s, left: (where(spot(c.id)).x - 65) * s, textAlign: 'center' }}>{c.title}</Text>
        ))}
      </View>
      <View style={[StyleSheet.absoluteFill, { flexDirection: 'row' }]}>
        {STOPS.map((c) => (
          <Pressable key={c.id} accessibilityRole="radio" accessibilityState={{ checked: c.id === choice }} accessibilityLabel={c.title} onPress={() => settle(c.id)} style={{ flex: 1 }} />
        ))}
      </View>
    </View>
  );
}
