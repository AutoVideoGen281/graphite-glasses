import { useCallback, useEffect, useMemo, useRef } from 'react';
import { AccessibilityInfo, Animated, Easing, Image, PanResponder, Pressable, View } from 'react-native';

import { Ping, Text, useFit, useLook } from './look';
import { says } from './Home';
import { useGlasses } from './Pairing';

// The turn is cut from the pairing film: 66 pictures, and the glasses at rest at 0. The last 21 are sharp, so a finger can
// hold the glasses anywhere in that half turn. The others are blurred by speed, and are only seen in a fast turn.
const TURN = 66;
const SHARP = 45;
const PICTURE = { w: 936, h: 480 };
/** The light on the frame, in that picture. */
const LIGHT = { x: 815, y: 158 };

/** Which part of a sheet is behind the window at each step. It jumps, never slides. */
function steps(first: number, last: number, from: number, cols: number, place: (col: number, row: number) => number) {
  const inputRange: number[] = [], outputRange: number[] = [];
  for (let i = first; i <= last; i++) {
    const n = i - from, to = place(n % cols, Math.floor(n / cols));
    inputRange.push(i - 0.5, i + 0.499);
    outputRange.push(to, to);
  }
  return { inputRange, outputRange, extrapolate: 'clamp' as const };
}

/** The person's glasses. A swipe turns them around, and their light shows the connection. */
export function Turntable() {
  const l = useLook();
  const { s, width } = useFit();
  const glasses = useGlasses();
  const state = glasses.state === 'connected' ? 'on' : glasses.state === 'looking' || glasses.state === 'connecting' ? 'looking' : 'off';
  const at = useRef(new Animated.Value(TURN)).current;
  const lit = useRef(new Animated.Value(0)).current;
  const here = useRef(new Animated.Value(state === 'on' ? 1 : 0)).current;
  const words = useRef(new Animated.Value(1)).current;
  const last = useRef(state);
  const still = useRef(false);
  useEffect(() => { AccessibilityInfo.isReduceMotionEnabled().then((on) => { still.current = on; }); }, []);

  const fade = (v: Animated.Value, toValue: number, duration: number) => Animated.timing(v, { toValue, duration, easing: Easing.out(Easing.quad), useNativeDriver: true });
  const away = useCallback(() => { fade(words, 0, 140).start(); }, [words]);
  const back = useCallback(() => { fade(words, 1, 320).start(); }, [words]);
  /** Once around, slowing down like in the film. */
  const spin = useCallback(() => {
    if (still.current) return;
    away();
    at.stopAnimation((now) => {
      Animated.timing(at, { toValue: 2 * TURN, duration: 1250 + (TURN - Math.min(now, TURN)) * 9, easing: Easing.out(Easing.quad), useNativeDriver: true })
        .start(({ finished }) => { if (finished) { at.setValue(TURN); back(); } });
    });
  }, [at, away, back]);

  // They turn once when they connect, and are dim while they aren't here.
  useEffect(() => {
    if (state === 'on' && last.current !== 'on') spin();
    last.current = state;
    fade(here, state === 'on' ? 1 : 0, 600).start();
    if (state !== 'looking' || still.current) {
      const a = Animated.sequence([Animated.delay(state === 'on' ? 200 : 0), fade(lit, state === 'on' ? 1 : 0, 500)]);
      a.start();
      return () => a.stop();
    }
    const ease = Easing.inOut(Easing.sin);
    const a = Animated.loop(Animated.sequence([
      Animated.timing(lit, { toValue: 1, duration: 900, easing: ease, useNativeDriver: true }),
      Animated.timing(lit, { toValue: 0, duration: 900, easing: ease, useNativeDriver: true }),
      Animated.delay(500),
    ]));
    a.start();
    return () => a.stop();
  }, [state, here, lit, spin]);

  const hand = useMemo(() => {
    let from = TURN;
    const letGo = (dx: number, vx: number) => {
      if (vx > 0.35 || (dx > 50 && from > TURN - 2)) return spin();
      // A fast swipe to the left carries on a little, then they come back.
      const home = Animated.spring(at, { toValue: TURN, tension: 26, friction: 8, overshootClamping: true, useNativeDriver: true });
      const on = vx < -0.5 ? Animated.timing(at, { toValue: SHARP + 0.6, duration: 260, easing: Easing.out(Easing.quad), useNativeDriver: true }) : undefined;
      (on ? Animated.sequence([on, home]) : home).start(({ finished }) => finished && back());
    };
    return PanResponder.create({
      onMoveShouldSetPanResponder: (_, g) => Math.abs(g.dx) > 6 && Math.abs(g.dx) > Math.abs(g.dy) * 1.3,
      onPanResponderGrant: () => { away(); at.stopAnimation((now) => { from = now > TURN ? TURN : now; }); },
      onPanResponderMove: (_, g) => at.setValue(Math.max(SHARP, Math.min(TURN, from + g.dx / (9.5 * s)))),
      onPanResponderTerminationRequest: () => false,
      onPanResponderRelease: (_, g) => letGo(g.dx, g.vx),
      onPanResponderTerminate: () => letGo(0, 0),
    });
  }, [at, away, back, s, spin]);

  const w = width;
  const h = (w * PICTURE.h) / PICTURE.w;
  const k = w / PICTURE.w;
  const now = useMemo(() => Animated.modulo(at, TURN), [at]);
  const only = (inputRange: number[], outputRange: number[]) => now.interpolate({ inputRange, outputRange, extrapolate: 'clamp' });
  const sheet = (source: number, cols: number, rows: number, first: number, end: number, from: number) => (
    <Animated.Image source={source} fadeDuration={0} resizeMode="stretch" style={{
      position: 'absolute', left: 0, top: 0, width: cols * w, height: rows * h,
      opacity: only([first - 0.5, first - 0.499, end + 0.499, end + 0.5], [0, 1, 1, 0]),
      transform: [{ translateX: now.interpolate(steps(first, end, from, cols, (c) => -c * w)) }, { translateY: now.interpolate(steps(first, end, from, cols, (_, r) => -r * h)) }],
    }} />
  );
  const x = LIGHT.x * k;
  const y = LIGHT.y * k;
  const status = says(glasses);
  return (
    <View style={{ paddingTop: 44 }}>
      {/* The swipe is on the outside, so it can take over from the tap. */}
      <View {...hand.panHandlers}>
        <Pressable accessibilityRole="imagebutton" accessibilityLabel={`Your glasses. ${status}`} accessibilityHint="Turns them around" onPress={spin}
          style={{ width: w, height: h, overflow: 'hidden' }}>
          <Animated.View style={{ width: w, height: h, opacity: here.interpolate({ inputRange: [0, 1], outputRange: [0.5, 1] }) }}>
            {sheet(l.turnFast, 5, 9, 1, SHARP - 1, 0)}
            {sheet(l.turnSlow, 4, 6, SHARP, TURN - 1, SHARP)}
            <Animated.View style={{ position: 'absolute', width: w, height: h, opacity: only([0, 0.5, 0.501, TURN - 0.501, TURN - 0.5], [1, 1, 0, 0, 1]) }}>
              <Image source={l.rest} fadeDuration={0} style={{ position: 'absolute', width: w, height: h }} />
              <Animated.Image source={l.restLit} fadeDuration={0} style={{ position: 'absolute', width: w, height: h, opacity: lit }} />
            </Animated.View>
          </Animated.View>
        </Pressable>
      </View>
      <Animated.View pointerEvents="none" style={{ position: 'absolute', left: 0, right: 0, top: 0, height: 44 + h, opacity: words }}>
        <View style={{ position: 'absolute', left: x - 0.5, top: 26, width: 1, height: 44 + y - 26 - 12, backgroundColor: l.ink, opacity: state === 'on' ? 0.55 : 0.25 }} />
        <View accessibilityLiveRegion="polite" style={{ position: 'absolute', right: w - x - 32 * s, top: 0 }}>
          <Text size={14} weight={500} mute={state !== 'on'} line={1.35}>{status}</Text>
        </View>
        {state === 'on' && <Ping x={x} y={44 + y} r={11} />}
      </Animated.View>
    </View>
  );
}
