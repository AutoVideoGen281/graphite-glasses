import { ReactNode, useEffect, useRef, useState } from 'react';
import { Alert, Animated, Appearance, Easing, Linking, Pressable, ScrollView, StyleSheet, View } from 'react-native';
import Svg, { Path } from 'react-native-svg';

import { refreshAccount, useAccount, useConnect } from './account';
import { Choice, Graphite, USAGE } from './graphite';
import { BAR, Busy, Button, ChatGPTLogo, FadeIn, Frost, Icon, IconName, RoundButton, Text, Title, useFit, useLook } from './look';
import { useGlasses } from './Pairing';
import { charge, chargeLength, panel } from './shapes';

export function Settings({ onBack, onSetUp, onSignedOut }: { onBack: () => void; onSetUp: () => void; onSignedOut: () => void }) {
  const l = useLook();
  const { top, bottom } = useFit();
  const account = useAccount();
  const { waiting, why, connect, cancel } = useConnect();
  const [note, setNote] = useState<string>();
  const glasses = useGlasses();
  const on = !!account?.planOn;

  const signOut = () => Alert.alert('Sign out of ChatGPT?', 'You can connect it again at any time.', [
    { text: 'Cancel', style: 'cancel' },
    {
      text: 'Sign out', style: 'destructive', onPress: async () => {
        const sure = await Graphite.signOut();
        setNote(sure ? undefined : 'You’re signed out here, but ChatGPT didn’t confirm it. You can remove Graphite in ChatGPT’s settings.');
        onSignedOut();
        refreshAccount();
      },
    },
  ]);

  const [title, says] = waiting ? ['Finish in your browser', 'This screen updates by itself.']
    : on ? ['ChatGPT is connected', account?.email ?? 'Answers use your own plan.']
    : account?.signedIn ? ['Your plan isn’t turned on', why ?? 'You’re signed in. Graphite still needs your OK to use your ChatGPT plan.']
    : ['ChatGPT isn’t connected', why ?? note ?? 'Answers use your own plan.\nIt needs ChatGPT Plus or Pro.'];

  return (
    <View style={{ flex: 1 }}>
      <ScrollView showsVerticalScrollIndicator={false} contentContainerStyle={{ paddingTop: top + 72, paddingBottom: bottom + 24 }}>
        <View style={{ alignItems: 'center', paddingHorizontal: 24 }}>
          <PlanLens state={waiting ? 'waiting' : on ? 'on' : 'off'} />
          <FadeIn key={account ? title + says : 'blank'} ms={320} style={styles.words}>
            {account && <>
              <Title size={24} style={{ textAlign: 'center' }}>{title}</Title>
              <Text mute size={15} accessibilityLiveRegion="polite" style={{ textAlign: 'center' }}>{says}</Text>
            </>}
          </FadeIn>
        </View>

        <View style={{ minHeight: BAR, marginHorizontal: 20, marginTop: 22 }}>
          {account && <FadeIn key={waiting ? 'waiting' : on ? 'on' : 'off'} ms={280}>
            {waiting ? <Busy title="Waiting" onCancel={cancel} />
              : on ? (
                <View style={{ flexDirection: 'row', gap: 10 }}>
                  <Soft title="Manage usage" onPress={() => Linking.openURL(USAGE)} />
                  <Soft title="Sign out" onPress={signOut} />
                </View>
              ) : <Button logo title="Continue with ChatGPT" onPress={() => { setNote(undefined); connect(); }} />}
          </FadeIn>}
        </View>

        <View style={{ paddingHorizontal: 20, marginTop: 44, gap: 14 }}>
          <Text accessibilityRole="header" size={17} weight={500} style={{ marginLeft: 4 }}>Appearance</Text>
          <AppearanceSwitch />
        </View>

        <View style={styles.glasses}>
          <View style={{ flex: 1, gap: 2 }}>
            <Text accessibilityRole="header" size={17} weight={500}>Glasses</Text>
            <View style={{ flexDirection: 'row', alignItems: 'center', gap: 8 }}>
              <View style={{ width: 8, height: 8, borderRadius: 4, borderWidth: 1.5, borderColor: glasses.state === 'connected' ? l.ink : l.mute, backgroundColor: glasses.state === 'connected' ? l.ink : undefined }} />
              <Text size={15} mute>{glasses.state === 'connected' ? 'Connected' : glasses.state === 'looking' || glasses.state === 'connecting' ? 'Looking for them' : 'Not connected'}</Text>
            </View>
          </View>
          <Soft title="Set up again" onPress={onSetUp} fit />
        </View>
      </ScrollView>

      <View style={{ position: 'absolute', left: 0, right: 0, top: 0, height: top + 56, backgroundColor: l.bg }} />
      <View pointerEvents="none" style={{ position: 'absolute', left: 70, right: 70, top: top + 4, height: 44, alignItems: 'center', justifyContent: 'center' }}>
        <Text accessibilityRole="header" size={17} weight={500} maxFontSizeMultiplier={1.3}>Settings</Text>
      </View>
      <View style={{ position: 'absolute', left: 16, top: top + 4 }}><RoundButton label="Back" onPress={onBack}><Icon name="back" /></RoundButton></View>
    </View>
  );
}

function Soft({ title, onPress, fit }: { title: string; onPress: () => void; fit?: boolean }) {
  return (
    <Pressable accessibilityRole="button" onPress={onPress} style={({ pressed }) => ({ flex: fit ? undefined : 1, opacity: pressed ? 0.6 : 1 })}>
      <Frost style={{ minHeight: fit ? 44 : BAR, borderRadius: BAR / 2, alignItems: 'center', justifyContent: 'center', paddingHorizontal: 18 }}>
        <Text size={fit ? 15 : 16} weight={500} maxFontSizeMultiplier={1.3}>{title}</Text>
      </Frost>
    </Pressable>
  );
}

const Line = Animated.createAnimatedComponent(Path);
const RUN = 110;
/** The battery's lens, with ChatGPT in it. Gray when it isn't connected, a light runs around while it connects, and the ring closes when it is. */
function PlanLens({ state }: { state: 'off' | 'waiting' | 'on' }) {
  const l = useLook();
  const { s } = useFit();
  const on = useRef(new Animated.Value(state === 'on' ? 1 : 0)).current;
  const run = useRef(new Animated.Value(0)).current;
  useEffect(() => {
    const a = Animated.timing(on, { toValue: state === 'on' ? 1 : 0, duration: state === 'on' ? 1100 : 420, easing: Easing.bezier(0.2, 0.7, 0.2, 1), useNativeDriver: false });
    a.start();
    return () => a.stop();
  }, [on, state]);
  useEffect(() => {
    if (state !== 'waiting') return;
    run.setValue(0);
    const a = Animated.loop(Animated.timing(run, { toValue: 1, duration: 1700, easing: Easing.linear, useNativeDriver: false }));
    a.start();
    return () => a.stop();
  }, [run, state]);
  const between = (from: number, to: number, a = 0, b = 1) => on.interpolate({ inputRange: [from, to], outputRange: [a, b], extrapolate: 'clamp' });
  const center = [StyleSheet.absoluteFill, { alignItems: 'center' as const, justifyContent: 'center' as const }];
  return (
    <View accessible accessibilityLabel={state === 'on' ? 'ChatGPT, connected' : state === 'waiting' ? 'ChatGPT, connecting' : 'ChatGPT, not connected'} style={{ width: 186 * s, height: 142 * s }}>
      <Svg width={186 * s} height={142 * s} viewBox="-3 -3 186 142" fill="none">
        <Path d={panel} fill={l.solid} stroke={l.line} strokeWidth={3} />
        {state === 'waiting' && <Line d={charge} stroke={l.ink} strokeWidth={3.5} strokeLinecap="round" strokeDasharray={[RUN, chargeLength - RUN]}
          strokeDashoffset={run.interpolate({ inputRange: [0, 1], outputRange: [0, -chargeLength] })} />}
        <Line d={charge} stroke={l.ink} strokeWidth={3.5} strokeLinecap="round" strokeOpacity={between(0, 0.03)} strokeDasharray={[chargeLength, chargeLength]}
          strokeDashoffset={on.interpolate({ inputRange: [0, 1], outputRange: [chargeLength, 0] })} />
      </Svg>
      <Animated.View style={[center, { opacity: between(0.2, 0.8, 1, 0) }]}><ChatGPTLogo size={52 * s} color={l.mute} /></Animated.View>
      <Animated.View style={[center, { opacity: between(0.2, 0.8) }]}><ChatGPTLogo size={52 * s} color={l.ink} /></Animated.View>
      <View style={{ position: 'absolute', right: 8 * s, bottom: 4 * s, width: 34, height: 34 }}>
        {state !== 'waiting' && <Animated.View style={[center, styles.badge, { backgroundColor: l.badge, borderColor: l.bg, opacity: between(0.5, 0.7, 1, 0) }]}><Icon name="minus" size={18} color={l.mute} bold /></Animated.View>}
        <Animated.View style={[center, styles.badge, { backgroundColor: l.full, borderColor: l.bg, opacity: between(0.72, 0.8), transform: [{ scale: on.interpolate({ inputRange: [0, 0.72, 0.9, 1], outputRange: [0.4, 0.4, 1.14, 1] }) }] }]}>
          <Icon name="check" size={18} color={l.onFull} bold />
        </Animated.View>
      </View>
    </View>
  );
}

const CHOICES: { id: Choice; title: string; icon: IconName }[] = [
  { id: 'light', title: 'Light', icon: 'sun' }, { id: 'dark', title: 'Dark', icon: 'moon' }, { id: 'system', title: 'System', icon: 'phone' },
];
/** React Native tells every screen, the status bar and the keyboard. */
export const applyLook = (c: Choice) => Appearance.setColorScheme(c === 'system' ? 'unspecified' : c);

function AppearanceSwitch() {
  const l = useLook();
  const [choice, setChoice] = useState<Choice>(() => Graphite.look());
  const [width, setWidth] = useState(0);
  const at = useRef(new Animated.Value(CHOICES.findIndex((c) => c.id === choice))).current;
  const each = (width - 12) / 3;
  const pick = (c: Choice, i: number) => {
    if (c === choice) return;
    setChoice(c);
    Graphite.setLook(c);
    Animated.timing(at, { toValue: i, duration: 340, easing: Easing.bezier(0.3, 0.8, 0.2, 1), useNativeDriver: true }).start();
    applyLook(c);
  };
  return (
    <View accessibilityRole="radiogroup" accessibilityLabel="Appearance" onLayout={(e) => setWidth(e.nativeEvent.layout.width)}>
      <Frost style={{ height: BAR, borderRadius: BAR / 2, flexDirection: 'row', padding: 5 }}>
        {width > 0 && <Animated.View style={{ position: 'absolute', left: 5, top: 5, width: each, bottom: 5, borderRadius: BAR / 2, backgroundColor: l.full, transform: [{ translateX: Animated.multiply(at, each) }] }} />}
        {CHOICES.map((c, i) => {
          const chosen = at.interpolate({ inputRange: [i - 1, i, i + 1], outputRange: [0, 1, 0], extrapolate: 'clamp' });
          const inside = (color: string): ReactNode => <><Icon name={c.icon} size={19} color={color} /><Text size={15} weight={500} style={{ color }} maxFontSizeMultiplier={1.15}>{c.title}</Text></>;
          return (
            <Pressable key={c.id} accessibilityRole="radio" accessibilityLabel={c.title} accessibilityState={{ checked: c.id === choice }} onPress={() => pick(c.id, i)} style={{ flex: 1 }}>
              <Animated.View style={[styles.choice, { opacity: Animated.subtract(1, chosen) }]}>{inside(l.mute)}</Animated.View>
              <Animated.View style={[styles.choice, { opacity: chosen }]}>{inside(l.onFull)}</Animated.View>
            </Pressable>
          );
        })}
      </Frost>
    </View>
  );
}

const styles = StyleSheet.create({
  words: { marginTop: 18, gap: 6, minHeight: 78, alignItems: 'center', maxWidth: 330 },
  badge: { borderWidth: 3, borderRadius: 17 },
  choice: { ...StyleSheet.absoluteFill, flexDirection: 'row', alignItems: 'center', justifyContent: 'center', gap: 7 },
  glasses: { flexDirection: 'row', alignItems: 'center', marginTop: 36, paddingLeft: 24, paddingRight: 20, gap: 16 },
});
