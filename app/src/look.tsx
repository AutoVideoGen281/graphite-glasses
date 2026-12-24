import { BlurView } from 'expo-blur';
import { ReactNode, useEffect, useRef, useState, useSyncExternalStore } from 'react';
import {
  AccessibilityInfo, Animated, Appearance, Easing, Platform, Pressable, StyleSheet, Text as RNText, TextProps, TextStyle, useColorScheme, useWindowDimensions, View, ViewStyle,
} from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import Svg, { Circle, Path } from 'react-native-svg';

import { chatgpt } from './shapes';

// Black and white only. Colour comes from the person's photos.
const black = {
  dark: true, bg: '#000000', clear: '#00000000', ink: '#f4f5f6', mute: '#a3a7ab', full: '#f4f5f6', onFull: '#000000',
  glass: 'rgba(38,39,41,.72)', solid: '#1d1e1f', badge: '#3a3c3f', line: 'rgba(255,255,255,.16)', word: '#f4f5f6',
  start: require('../assets/glasses/start-black.webp'), gpt: require('../assets/glasses/gpt-black.webp'), wait: require('../assets/glasses/wait-black.webp'),
  lost: require('../assets/glasses/lost-black.webp'), home: require('../assets/glasses/home-black.webp'), spin: require('../assets/glasses/spin-black.mp4'),
  rest: require('../assets/glasses/rest-black.webp'), restLit: require('../assets/glasses/rest-lit-black.webp'),
  turnFast: require('../assets/glasses/turn-fast-black.webp'), turnSlow: require('../assets/glasses/turn-slow-black.webp'),
};
export type Look = typeof black;
const white: Look = {
  dark: false, bg: '#ffffff', clear: '#ffffff00', ink: '#101113', mute: '#5d6166', full: '#101113', onFull: '#ffffff',
  glass: 'rgba(255,255,255,.72)', solid: '#f6f7f7', badge: '#dfe1e4', line: 'rgba(16,17,19,.12)', word: '#d3d6d9',
  start: require('../assets/glasses/start-white.webp'), gpt: require('../assets/glasses/gpt-white.webp'), wait: require('../assets/glasses/wait-white.webp'),
  lost: require('../assets/glasses/lost-white.webp'), home: require('../assets/glasses/home-white.webp'), spin: require('../assets/glasses/spin-white.mp4'),
  rest: require('../assets/glasses/rest-white.webp'), restLit: require('../assets/glasses/rest-lit-white.webp'),
  turnFast: require('../assets/glasses/turn-fast-white.webp'), turnSlow: require('../assets/glasses/turn-slow-white.webp'),
};
/** The look picked in Settings. Light and Dark are used as picked: on Android, React Native can come back
 * with the phone's look after the screen is closed and opened again, so only Same as phone asks the phone. */
let chosen: 'system' | 'light' | 'dark' = 'system';
const watchers = new Set<() => void>();
export function chooseLook(c: 'system' | 'light' | 'dark') {
  if (c === chosen) return;
  chosen = c;
  watchers.forEach((w) => w());
}
const watch = (w: () => void) => { watchers.add(w); return () => { watchers.delete(w); }; };
export function useLook() {
  const picked = useSyncExternalStore(watch, () => chosen);
  const phone = useColorScheme();
  return (picked === 'system' ? phone : picked) === 'light' ? white : black;
}

/** The design is drawn 390 wide. `s` fits it to this phone. */
export function useFit() {
  const { width, height } = useWindowDimensions();
  const edge = useSafeAreaInsets();
  return { s: width / 390, width, height, top: Math.max(edge.top, 20), bottom: Math.max(edge.bottom, 14) + 8 };
}

const fonts = { 400: 'Geist', 500: 'Geist-Medium', 600: 'Geist-SemiBold' };
type TextLook = { size?: number; weight?: 400 | 500 | 600; mute?: boolean; tight?: number; line?: number };
export const type = (l: Look, { size = 16, weight = 400, mute, tight = 0, line = 1.45 }: TextLook = {}): TextStyle => ({
  fontFamily: fonts[weight], fontSize: size, letterSpacing: size * tight, lineHeight: Math.round(size * line), color: mute ? l.mute : l.ink,
});
export function Text({ size, weight, mute, tight, line, style, ...rest }: TextProps & TextLook) {
  return <RNText maxFontSizeMultiplier={1.5} {...rest} style={[type(useLook(), { size, weight, mute, tight, line }), style]} />;
}
export const Title = (p: TextProps & TextLook) => <Text accessibilityRole="header" size={28} weight={500} tight={-0.03} line={1.16} {...p} />;

export const BAR = 58;

/** Frosted glass. Android gets a solid colour, because blur is slow there. */
export function Frost({ style, children }: { style?: ViewStyle; children?: ReactNode }) {
  const l = useLook();
  return (
    <View style={[{ overflow: 'hidden', borderWidth: 1, borderColor: l.line, backgroundColor: Platform.OS === 'ios' ? undefined : l.solid }, style]}>
      {Platform.OS === 'ios' && (
        <BlurView intensity={40} tint={l.dark ? 'dark' : 'light'} style={[StyleSheet.absoluteFill, { backgroundColor: l.glass }]} />
      )}
      {children}
    </View>
  );
}

export function Button({ title, onPress, logo }: { title: string; onPress: () => void; logo?: boolean }) {
  const l = useLook();
  return (
    <Pressable accessibilityRole="button" accessibilityLabel={title} onPress={onPress}
      style={({ pressed }) => [styles.button, { backgroundColor: l.full, opacity: pressed ? 0.82 : 1, transform: [{ scale: pressed ? 0.985 : 1 }] }]}>
      {logo && <ChatGPTLogo size={21} color={l.onFull} />}
      <Text size={17} weight={500} style={{ color: l.onFull }} maxFontSizeMultiplier={1.3}>{title}</Text>
    </Pressable>
  );
}

/** The button's place while the app is busy. */
export function Busy({ title, onCancel }: { title: string; onCancel?: () => void }) {
  return (
    <Frost style={styles.busy}>
      <Text size={17} weight={500} accessibilityLiveRegion="polite" maxFontSizeMultiplier={1.3} style={{ flex: 1 }}>{title}</Text>
      {onCancel && <TextButton title="Cancel" onPress={onCancel} />}
      <Spinner />
    </Frost>
  );
}

export function TextButton({ title, onPress, line, size = 15 }: { title: string; onPress: () => void; line?: boolean; size?: number }) {
  return (
    <Pressable accessibilityRole="button" onPress={onPress} hitSlop={8} style={({ pressed }) => ({ minHeight: 44, justifyContent: 'center', opacity: pressed ? 0.6 : 1 })}>
      <Text size={size} weight={line ? 500 : 400} mute={!line} style={line && { textDecorationLine: 'underline' }}>{title}</Text>
    </Pressable>
  );
}

export function RoundButton({ label, onPress, children }: { label: string; onPress: () => void; children: ReactNode }) {
  return (
    <Pressable accessibilityRole="button" accessibilityLabel={label} onPress={onPress} hitSlop={6} style={({ pressed }) => ({ opacity: pressed ? 0.7 : 1 })}>
      <Frost style={styles.round}>{children}</Frost>
    </Pressable>
  );
}

const lines = {
  back: 'M14.5 5.5L8 12l6.5 6.5',
  send: 'M12 19V5.5M6 11.5l6-6 6 6',
  settings: 'M4 8h9M17 8h3M4 16h3M11 16h9M13 8a2 2 0 1 0 4 0a2 2 0 1 0-4 0M7 16a2 2 0 1 0 4 0a2 2 0 1 0-4 0',
  new: 'M12 5.5v13M5.5 12h13',
  out: 'M9.5 6.5h8v8M17.5 6.5L7 17',
  chats: 'M5 7.5h14M5 12h14M5 16.5h8.5',
  check: 'M6.5 12.5l3.8 3.8 7.2-8',
  minus: 'M7.5 12h9',
  next: 'M9.5 5.5L16 12l-6.5 6.5',
  close: 'M7.5 7.5l9 9M16.5 7.5l-9 9',
  play: 'M9.5 7.8v8.4l6.8-4.2Z',
  stop: 'M8.6 8.6h6.8v6.8H8.6Z',
  /** A paper plane, for messages. */
  plane: 'M20.5 3.8L3.6 10.6l6.1 2.3M20.5 3.8l-3.2 15.8-7.6-6.7M20.5 3.8L9.7 12.9v5.6l3-3.1',
};
export type IconName = keyof typeof lines;
export function Icon({ name, color, size = 22, bold }: { name: IconName; color?: string; size?: number; bold?: boolean }) {
  const l = useLook();
  return (
    <Svg width={size} height={size} viewBox="0 0 24 24" fill="none">
      <Path d={lines[name]} stroke={color ?? l.ink} strokeWidth={bold ? 2.4 : 1.6} strokeLinecap="round" strokeLinejoin="round" />
    </Svg>
  );
}
export function ChatGPTLogo({ size, color }: { size: number; color: string }) {
  return <Svg width={size} height={size} viewBox="0 0 21 21"><Path d={chatgpt} fill={color} /></Svg>;
}

/** A value that runs from 0 to 1 again and again. */
function useLoop(ms: number, easing: (n: number) => number) {
  const v = useRef(new Animated.Value(0)).current;
  useEffect(() => {
    const a = Animated.loop(Animated.timing(v, { toValue: 1, duration: ms, easing, useNativeDriver: true }));
    a.start();
    return () => a.stop();
  }, [v, ms, easing]);
  return v;
}

export function Spinner() {
  const l = useLook();
  const v = useLoop(800, Easing.linear);
  return (
    <Animated.View style={{ width: 44, height: 44, transform: [{ rotate: v.interpolate({ inputRange: [0, 1], outputRange: ['0deg', '360deg'] }) }] }}>
      <Svg width={44} height={44} viewBox="0 0 44 44" fill="none">
        <Circle cx={22} cy={22} r={10} stroke={l.line} strokeWidth={2} />
        <Path d="M22 12a10 10 0 0 1 10 10" stroke={l.ink} strokeWidth={2} strokeLinecap="round" />
      </Svg>
    </Animated.View>
  );
}

const out = Easing.out(Easing.cubic);
/** A ring that spreads from the glasses' light. */
export function Ping({ x, y, r = 15 }: { x: number; y: number; r?: number }) {
  const l = useLook();
  const v = useLoop(2200, out);
  return (
    <Animated.View pointerEvents="none" style={{
      position: 'absolute', left: x - r, top: y - r, width: 2 * r, height: 2 * r, borderRadius: r, borderWidth: 1, borderColor: l.ink,
      opacity: v.interpolate({ inputRange: [0, 1], outputRange: [0.9, 0] }), transform: [{ scale: v.interpolate({ inputRange: [0, 1], outputRange: [0.4, 1.8] }) }],
    }} />
  );
}

/** Appears softly. */
export function FadeIn({ children, style, ms = 420, delay = 0 }: { children?: ReactNode; style?: ViewStyle | ViewStyle[]; ms?: number; delay?: number }) {
  const v = useRef(new Animated.Value(0)).current;
  useEffect(() => { Animated.timing(v, { toValue: 1, duration: ms, delay, easing: out, useNativeDriver: true }).start(); }, [v, ms, delay]);
  return <Animated.View style={[style, { opacity: v }]}>{children}</Animated.View>;
}

type Spread = { x: number; y: number; color: string; apply: () => void };
let startSpread: ((s?: Spread) => void) | undefined;
/** Changes the look by letting the new colour spread over the screen from one point. */
export function spreadLook(c: 'system' | 'light' | 'dark', x: number, y: number, apply: () => void) {
  const now = (chosen === 'system' ? Appearance.getColorScheme() : chosen) === 'light' ? 'light' : 'dark';
  // What the phone uses is only known once it is asked, so Same as phone fades instead.
  if (c === 'system' || c === now || !startSpread) { startSpread?.(); apply(); return; }
  AccessibilityInfo.isReduceMotionEnabled().then((still) => {
    if (still) apply(); else startSpread?.({ x, y, color: (c === 'light' ? white : black).bg, apply });
  });
}

/** When the phone or the person changes between light and dark, the old colour fades away. */
export function LookFade() {
  const { bg } = useLook();
  const last = useRef(bg);
  const [from, setFrom] = useState<string>();
  const [spread, setSpread] = useState<Spread>();
  useEffect(() => { startSpread = setSpread; return () => { startSpread = undefined; }; }, []);
  if (last.current !== bg) { if (!spread) setFrom(last.current); last.current = bg; }
  if (spread) return <Spreading key={`${spread.color}${spread.x}`} {...spread} onDone={() => setSpread(undefined)} />;
  return from ? <FadeOut key={from} color={from} onDone={() => setFrom(undefined)} /> : null;
}
function Spreading({ x, y, color, apply, onDone }: Spread & { onDone: () => void }) {
  const { width, height } = useWindowDimensions();
  const r = Math.hypot(Math.max(x, width - x), Math.max(y, height - y)) + 40;
  const size = useRef(new Animated.Value(0)).current;
  const cover = useRef(new Animated.Value(1)).current;
  useEffect(() => {
    const a = Animated.timing(size, { toValue: 1, duration: 460, easing: Easing.bezier(0.5, 0, 0.6, 1), useNativeDriver: true });
    let b: Animated.CompositeAnimation | undefined;
    a.start(({ finished }) => {
      if (!finished) return;
      apply();
      b = Animated.timing(cover, { toValue: 0, duration: 420, delay: 60, easing: out, useNativeDriver: true });
      b.start((end) => end.finished && onDone());
    });
    return () => { a.stop(); b?.stop(); };
  }, []);
  return (
    <Animated.View pointerEvents="none" style={{
      position: 'absolute', left: x - r, top: y - r, width: 2 * r, height: 2 * r, borderRadius: r, backgroundColor: color,
      opacity: cover, transform: [{ scale: size.interpolate({ inputRange: [0, 1], outputRange: [0.001, 1] }) }],
    }} />
  );
}
function FadeOut({ color, onDone }: { color: string; onDone: () => void }) {
  const v = useRef(new Animated.Value(1)).current;
  useEffect(() => { Animated.timing(v, { toValue: 0, duration: 420, easing: out, useNativeDriver: true }).start(({ finished }) => finished && onDone()); }, [v]);
  return <Animated.View pointerEvents="none" style={[StyleSheet.absoluteFill, { backgroundColor: color, opacity: v }]} />;
}

/** Fades from one screen to the next. The old one stays underneath until the new one is there. */
export function Screens({ name, children }: { name: string; children: ReactNode }) {
  const l = useLook();
  const [layers, setLayers] = useState([name]);
  const last = useRef<Record<string, ReactNode>>({});
  last.current[name] = children;
  if (layers[layers.length - 1] !== name) setLayers([layers[layers.length - 1], name]);
  useEffect(() => {
    const t = setTimeout(() => {
      setLayers([name]);
      last.current = { [name]: last.current[name] };
    }, 460);
    return () => clearTimeout(t);
  }, [name]);
  return (
    <View style={{ flex: 1, backgroundColor: l.bg }}>
      {layers.map((n) => (
        <FadeIn key={n} style={[StyleSheet.absoluteFill as ViewStyle, { backgroundColor: l.bg }]}>
          <View style={{ flex: 1 }} pointerEvents={n === name ? 'auto' : 'none'} accessibilityElementsHidden={n !== name}
            importantForAccessibility={n === name ? 'auto' : 'no-hide-descendants'}>
            {last.current[n]}
          </View>
        </FadeIn>
      ))}
    </View>
  );
}

const styles = StyleSheet.create({
  button: { minHeight: BAR, borderRadius: BAR / 2, flexDirection: 'row', alignItems: 'center', justifyContent: 'center', gap: 10, paddingHorizontal: 20 },
  busy: { minHeight: BAR, borderRadius: BAR / 2, flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', paddingLeft: 24, paddingRight: 6 },
  round: { width: 44, height: 44, borderRadius: 22, alignItems: 'center', justifyContent: 'center' },
});
