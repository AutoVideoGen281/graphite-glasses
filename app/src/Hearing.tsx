import { useEffect, useRef } from 'react';
import { Animated, Easing, Pressable, View } from 'react-native';
import Svg, { Path } from 'react-native-svg';

import { Graphite } from './graphite';
import { FadeIn, Frost, Text, useFit, useLook } from './look';
import { useSpeech } from './speech';

const W = 342;
const BARS = Array.from({ length: 57 }, (_, i) => {
  const tall = 2.5 + 9 * Math.abs(Math.sin(i / 2.7) * Math.cos(i / 7.1 + 0.6));
  return `M${3 + i * 6} ${(14 - tall).toFixed(1)}V${(14 + tall).toFixed(1)}`;
}).join('');

/** What the glasses need to understand speech is one download. This is here until it's done, as a line of sound that lights up. */
export function Hearing() {
  const l = useLook();
  const { s } = useFit();
  const { hearing } = useSpeech();
  const at = useRef(new Animated.Value(hearing?.done ?? 0)).current;
  useEffect(() => {
    Animated.timing(at, { toValue: hearing?.done ?? 0, duration: 600, easing: Easing.out(Easing.quad), useNativeDriver: false }).start();
  }, [at, hearing?.done]);
  if (!hearing || hearing.state === 'ready') return null;

  const going = hearing.state === 'loading';
  const [title, says] = going ? ['Learning to hear you', `${Math.floor(hearing.done * 100)}% of ${hearing.mb} MB`]
    : hearing.state === 'failed' ? ['Your glasses can’t hear you yet', hearing.problem ?? 'The download stopped.']
    : ['Your glasses can’t hear you yet', hearing.state === 'wifi' ? `They need one download, ${hearing.mb} MB. It starts by itself on Wi-Fi.` : `They need one download, ${hearing.mb} MB.`];
  const bars = (color: string) => <Svg width={W * s} height={28 * s} viewBox={`0 0 ${W} 28`} fill="none"><Path d={BARS} stroke={color} strokeWidth={2.6} strokeLinecap="round" /></Svg>;
  return (
    <FadeIn ms={320} style={{ alignItems: 'center', paddingHorizontal: 24, paddingBottom: 34 }}>
      <View accessible accessibilityRole="progressbar" accessibilityLabel={title} accessibilityValue={{ min: 0, max: 100, now: Math.floor(hearing.done * 100) }} style={{ width: W * s, height: 28 * s, marginTop: 8 }}>
        {bars(l.badge)}
        <Animated.View style={{ position: 'absolute', left: 0, height: 28 * s, overflow: 'hidden', width: at.interpolate({ inputRange: [0, 1], outputRange: [0, W * s], extrapolate: 'clamp' }) }}>{bars(l.ink)}</Animated.View>
      </View>
      <Text size={17} weight={500} style={{ marginTop: 14, textAlign: 'center' }}>{title}</Text>
      <Text size={15} mute style={{ marginTop: 3, textAlign: 'center', maxWidth: 310 }}>{says}</Text>
      <Pill title={going ? 'Stop' : hearing.state === 'failed' ? 'Try again' : 'Download'} onPress={() => (going ? Graphite.stopSpeech('hearing') : Graphite.getSpeech('hearing'))} style={{ marginTop: 14 }} />
    </FadeIn>
  );
}

/** A small frosted button. */
export function Pill({ title, label, onPress, style }: { title: string; label?: string; onPress: () => void; style?: object }) {
  return (
    <Pressable accessibilityRole="button" accessibilityLabel={label ?? title} onPress={onPress} hitSlop={6}
      style={({ pressed }) => [{ opacity: pressed ? 0.75 : 1, transform: [{ scale: pressed ? 0.97 : 1 }] }, style]}>
      <Frost style={{ height: 46, borderRadius: 23, paddingHorizontal: 22, alignItems: 'center', justifyContent: 'center' }}>
        <Text size={16} weight={500} maxFontSizeMultiplier={1.2}>{title}</Text>
      </Frost>
    </Pressable>
  );
}
