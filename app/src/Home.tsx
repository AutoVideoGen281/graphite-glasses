import { LinearGradient } from 'expo-linear-gradient';
import { useEffect, useRef } from 'react';
import { Animated, Easing, Pressable, ScrollView, View } from 'react-native';
import Svg, { ClipPath, Defs, G, Image as SvgImage, LinearGradient as SvgGradient, Path, Stop } from 'react-native-svg';

import { Glasses } from './graphite';
import { BAR, Frost, Icon, Ping, Text, useFit, useLook } from './look';
import { useGlasses } from './Pairing';
import { Stage } from './Setup';
import { Place } from './setup-parts';
import { useSpeech } from './speech';
import { charge, chargeLength, lensLeft, lensRight, panel } from './shapes';

// Placeholders until the glasses send their battery and their photos.
const BATTERY = 58;
const HOURS = 12;
const PHOTOS = [
  { source: require('../assets/photos/sea.webp'), label: 'Video: Open sea at sunset', video: '0:24', y: 0.6 },
  { source: require('../assets/photos/arches.webp'), label: 'White building with rows of arches', y: 0.6 },
  { source: require('../assets/photos/stairs.webp'), label: 'Spiral staircase seen from above', y: 0.48 },
  { source: require('../assets/photos/dunes.webp'), label: 'Video: Sand dunes by the sea', video: '1:08', y: 0.42 },
  { source: require('../assets/photos/lemons.webp'), label: 'Lemons on a blue plate', y: 0.52 },
  { source: require('../assets/photos/coffee.webp'), label: 'Cup of black coffee on a green table', y: 0.42 },
];

export const says = ({ state, problem }: Glasses) =>
  state === 'connected' ? 'Connected' : state === 'connecting' ? 'Connecting' : state === 'looking' ? 'Looking for your glasses'
    : state === 'blocked' ? 'Bluetooth isn’t allowed' : problem ?? 'Not connected';

export function Home({ onAsk, onSettings }: { onAsk: () => void; onSettings: () => void }) {
  const l = useLook();
  const { s, top, bottom, width } = useFit();
  const glasses = useGlasses();
  const { hearing } = useSpeech();
  // Connected glasses still can't hear until the phone has what understands speech.
  const deaf = glasses.state === 'connected' && hearing && hearing.state !== 'ready';
  const x = 333.8 * s;
  const y = 205.5 * s;
  return (
    <View style={{ flex: 1 }}>
      <ScrollView showsVerticalScrollIndicator={false} contentContainerStyle={{ paddingBottom: bottom + BAR + 60 }}>
        <View style={{ height: 412 * s }}>
          <Stage />
          <View style={{ position: 'absolute', left: 24, top, height: 44, justifyContent: 'center' }}>
            <Text accessibilityRole="header" size={17} weight={500}>Your glasses</Text>
          </View>
          <Pressable accessibilityRole="button" accessibilityLabel="Settings" onPress={onSettings}
            style={({ pressed }) => ({ position: 'absolute', right: 14, top, width: 44, height: 44, alignItems: 'center', justifyContent: 'center', opacity: pressed ? 0.6 : 1 })}>
            <Icon name="settings" />
          </Pressable>
          <LinearGradient colors={[l.clear, l.ink]} style={{ position: 'absolute', left: x - 0.5, top: 138 * s, width: 1, height: y - 138 * s - 8 }} />
          <View accessibilityLiveRegion="polite" style={{ position: 'absolute', right: 40 * s, top: 112 * s }}><Text size={14} weight={500} line={1.35}>{!deaf ? says(glasses) : hearing.state === 'loading' ? `Learning to hear you, ${Math.floor(hearing.done * 100)}%` : 'Can’t hear you yet. See Settings'}</Text></View>
          {glasses.state === 'connected' && <Ping x={x} y={y} r={10} />}
          <Battery />
        </View>
        <View style={{ height: 44, paddingHorizontal: 24, justifyContent: 'center' }}><Text accessibilityRole="header" size={22} weight={500} tight={-0.02} line={1.3}>Latest</Text></View>
        <View style={{ flexDirection: 'row', flexWrap: 'wrap', gap: 14 * s, paddingHorizontal: 24 * s, marginTop: 8 }}>
          {PHOTOS.map((p, i) => <Photo key={p.label} {...p} left={i % 2 === 0} w={164 * s} />)}
        </View>
      </ScrollView>
      <LinearGradient pointerEvents="none" colors={[l.clear, l.bg]} locations={[0, 0.75]} style={{ position: 'absolute', left: 0, bottom: 0, width, height: bottom + BAR + 64 }} />
      <Place>
        <Pressable accessibilityRole="button" accessibilityLabel="Ask anything" onPress={onAsk} style={({ pressed }) => ({ opacity: pressed ? 0.85 : 1 })}>
          <Frost style={{ height: BAR, borderRadius: BAR / 2, flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', paddingLeft: 23, paddingRight: 6 }}>
            <Text maxFontSizeMultiplier={1.3}>Ask anything</Text>
            <View style={{ width: 44, height: 44, borderRadius: 22, backgroundColor: l.full, alignItems: 'center', justifyContent: 'center' }}><Icon name="send" color={l.onFull} size={20} /></View>
          </Frost>
        </Pressable>
      </Place>
    </View>
  );
}

const Line = Animated.createAnimatedComponent(Path);
function Battery() {
  const l = useLook();
  const { s } = useFit();
  const v = useRef(new Animated.Value(0)).current;
  useEffect(() => { Animated.timing(v, { toValue: 1, duration: 1400, easing: Easing.bezier(0.2, 0.7, 0.2, 1), useNativeDriver: false }).start(); }, [v]);
  const full = (chargeLength * BATTERY) / 100;
  return (
    <View accessible accessibilityLabel={`Battery at ${BATTERY} percent, ${HOURS} hours left`}
      style={{ position: 'absolute', left: 0, right: 0, top: 246 * s, height: 142 * s, alignItems: 'center', justifyContent: 'center' }}>
      <Svg width={186 * s} height={142 * s} viewBox="-3 -3 186 142" fill="none" style={{ position: 'absolute' }}>
        <Defs>
          <SvgGradient id="charge" x1="0" y1="0" x2="1" y2="1">
            <Stop offset="0" stopColor={l.dark ? '#ffffff' : '#0b0c0d'} /><Stop offset="1" stopColor={l.dark ? '#8b9299' : '#7d838a'} />
          </SvgGradient>
        </Defs>
        <Path d={panel} fill={l.dark ? 'rgba(12,12,13,.7)' : 'rgba(255,255,255,.78)'} stroke={l.dark ? 'rgba(255,255,255,.16)' : 'rgba(0,0,0,.10)'} strokeWidth={3} />
        <Line d={charge} stroke="url(#charge)" strokeWidth={3.5} strokeLinecap="round" strokeDasharray={[full, chargeLength]}
          strokeDashoffset={v.interpolate({ inputRange: [0, 1], outputRange: [full, 0] })} />
      </Svg>
      <Text size={46 * s} tight={-0.045} line={1.08} allowFontScaling={false}>{BATTERY}%</Text>
      <Text size={14 * s} line={1.35} allowFontScaling={false}>{HOURS} hours left</Text>
    </View>
  );
}

function Photo({ source, label, video, y, left, w }: (typeof PHOTOS)[number] & { left: boolean; w: number }) {
  const h = (w * 125.2) / 164;
  const id = left ? 'lensLeft' : 'lensRight';
  const tall = (164 * 1080) / 810;
  return (
    <View accessible accessibilityRole="image" accessibilityLabel={label} style={{ width: w, height: h }}>
      <Svg width={w} height={h} viewBox="0 0 164 125.2">
        <Defs><ClipPath id={id}><Path d={left ? lensLeft : lensRight} /></ClipPath></Defs>
        <G clipPath={`url(#${id})`}><SvgImage href={source} x={0} y={(125.2 - tall) * y} width={164} height={tall} preserveAspectRatio="none" /></G>
      </Svg>
      {video && (
        <View style={{ position: 'absolute', bottom: 16, alignSelf: 'center', flexDirection: 'row', alignItems: 'center', gap: 6, height: 24, paddingHorizontal: 10, borderRadius: 12, backgroundColor: 'rgba(0,0,0,.62)' }}>
          <Svg width={11} height={12} viewBox="0 0 11 12"><Path fill="#fff" d="M1 1.2v9.6c0 .5.5.8.9.5l8-4.8c.4-.2.4-.8 0-1L1.9.7C1.5.4 1 .7 1 1.2Z" /></Svg>
          <Text size={13} weight={500} allowFontScaling={false} style={{ color: '#fff' }}>{video}</Text>
        </View>
      )}
    </View>
  );
}
