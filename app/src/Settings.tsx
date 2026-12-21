import { ReactNode, useEffect, useRef, useState } from 'react';
import { Alert, Animated, Appearance, Easing, Linking, Platform, Pressable, ScrollView, StyleSheet, View } from 'react-native';
import Svg, { Path } from 'react-native-svg';

import { refreshAccount, useAccount, useConnect } from './account';
import { Choice, Graphite, USAGE, VoiceChoice } from './graphite';
import { Busy, Button, ChatGPTLogo, chooseLook, FadeIn, Icon, IconName, RoundButton, Text, Title, useFit, useLook } from './look';
import { useGlasses } from './Pairing';
import { useTelegram } from './telegram';
import { charge, chargeLength, panel } from './shapes';

export function Settings({ onBack, onSetUp, onSignedOut, onTelegram }: { onBack: () => void; onSetUp: () => void; onSignedOut: () => void; onTelegram: () => void }) {
  const l = useLook();
  const { top, bottom } = useFit();
  const account = useAccount();
  const { waiting, why, connect, cancel } = useConnect();
  const [note, setNote] = useState<string>();
  const glasses = useGlasses();
  const telegram = useTelegram();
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

        {account && <FadeIn key={waiting ? 'waiting' : on ? 'on' : 'off'} ms={280} style={{ marginTop: on ? 10 : 22 }}>
          {waiting ? <View style={{ marginHorizontal: 20 }}><Busy title="Waiting" onCancel={cancel} /></View>
            : on ? (
              <Section>
                <Row title="Manage usage" onPress={() => Linking.openURL(USAGE)} end={<Icon name="out" size={20} color={l.mute} />} role="link" />
                <Row title="Sign out" onPress={signOut} />
              </Section>
            ) : <View style={{ marginHorizontal: 20 }}><Button logo title="Continue with ChatGPT" onPress={() => { setNote(undefined); connect(); }} /></View>}
        </FadeIn>}

        <Section title="Connectors">
          <Row title="Telegram" onPress={onTelegram} start={<Icon name="plane" size={21} color={l.mute} />}
            end={<View style={{ flexDirection: 'row', alignItems: 'center', gap: 6 }}>
              <Text size={15} mute>{telegram.state === 'connected' ? 'On' : telegram.state === 'off' || telegram.state === 'unavailable' ? 'Off' : 'Setting up'}</Text>
              <Icon name="next" size={18} color={l.mute} />
            </View>} />
        </Section>

        <Section title="Voice">
          <VoiceRows />
        </Section>

        <Section title="Appearance">
          <AppearanceRows />
        </Section>

        <Section title="Glasses">
          <Row title={glasses.state === 'connected' ? 'Connected' : glasses.state === 'looking' || glasses.state === 'connecting' ? 'Looking for them' : 'Not connected'}
            end={<View style={{ width: 8, height: 8, borderRadius: 4, borderWidth: 1.5, borderColor: glasses.state === 'connected' ? l.ink : l.mute, backgroundColor: glasses.state === 'connected' ? l.ink : undefined }} />} />
          <Row title="Set up again" onPress={onSetUp} />
        </Section>
      </ScrollView>

      <View style={{ position: 'absolute', left: 0, right: 0, top: 0, height: top + 56, backgroundColor: l.bg }} />
      <View pointerEvents="none" style={{ position: 'absolute', left: 70, right: 70, top: top + 4, height: 44, alignItems: 'center', justifyContent: 'center' }}>
        <Text accessibilityRole="header" size={17} weight={500} maxFontSizeMultiplier={1.3}>Settings</Text>
      </View>
      <View style={{ position: 'absolute', left: 16, top: top + 4 }}><RoundButton label="Back" onPress={onBack}><Icon name="back" /></RoundButton></View>
    </View>
  );
}

/** A plain list: rows with thin lines between them, like the phone's own settings. */
function Section({ title, children }: { title?: string; children: ReactNode }) {
  const l = useLook();
  return (
    <View style={{ marginTop: title ? 36 : 0 }}>
      {title && <Text accessibilityRole="header" size={14} mute style={{ marginHorizontal: 24, marginBottom: 8 }}>{title}</Text>}
      <View style={{ borderTopWidth: StyleSheet.hairlineWidth, borderColor: l.line }}>{children}</View>
    </View>
  );
}
function Row({ title, onPress, end, start, role = 'button', checked }: { title: string; onPress?: () => void; end?: ReactNode; start?: ReactNode; role?: 'button' | 'link' | 'radio'; checked?: boolean }) {
  const l = useLook();
  const inside = (
    <View style={[styles.row, { borderColor: l.line }]}>
      {start}
      <Text size={17} style={{ flex: 1 }} maxFontSizeMultiplier={1.4}>{title}</Text>
      {end}
    </View>
  );
  if (!onPress) return <View accessible>{inside}</View>;
  return (
    <Pressable accessibilityRole={role} accessibilityState={role === 'radio' ? { checked } : undefined} onPress={onPress}
      style={({ pressed }) => ({ backgroundColor: pressed ? l.solid : undefined })}>
      {inside}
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
  { id: 'system', title: 'Same as phone', icon: 'phone' }, { id: 'light', title: 'Light', icon: 'sun' }, { id: 'dark', title: 'Dark', icon: 'moon' },
];
/** React Native tells every screen, the status bar and the keyboard. */
export function applyLook(c: Choice) {
  chooseLook(c);
  Appearance.setColorScheme(c === 'system' ? 'unspecified' : c);
}
/** The home screen icon follows the look too. Android can't follow the phone by itself, so it gets the phone's look now. */
export function iconFor(c: Choice) {
  if (Platform.OS === 'ios') return Graphite.setIcon(c);
  Graphite.setIcon(c === 'system' ? (Appearance.getColorScheme() === 'light' ? 'light' : 'dark') : c);
}

function AppearanceRows() {
  const l = useLook();
  const [choice, setChoice] = useState<Choice>(() => Graphite.look());
  const pick = (c: Choice) => {
    if (c === choice) return;
    setChoice(c);
    Graphite.setLook(c);
    applyLook(c);
    // After the screen has changed colour, so the two don't happen at once.
    setTimeout(() => iconFor(c), 500);
  };
  return (
    <View accessibilityRole="radiogroup" accessibilityLabel="Appearance">
      {CHOICES.map((c) => (
        <Row key={c.id} role="radio" checked={c.id === choice} title={c.title} onPress={() => pick(c.id)}
          start={<Icon name={c.icon} size={21} color={l.mute} />}
          end={c.id === choice ? <Icon name="check" size={22} color={l.ink} bold /> : <View style={{ width: 22 }} />} />
      ))}
    </View>
  );
}

const VOICES: { id: VoiceChoice; title: string }[] = [{ id: 'female', title: 'Female' }, { id: 'male', title: 'Male' }];
/** The voice the glasses answer with. Picking one says a short sample on the phone. */
function VoiceRows() {
  const l = useLook();
  const [choice, setChoice] = useState<VoiceChoice>(() => Graphite.voice());
  const pick = (v: VoiceChoice) => {
    setChoice(v);
    Graphite.setVoice(v);
    Graphite.previewVoice(v);
  };
  return (
    <View accessibilityRole="radiogroup" accessibilityLabel="Voice">
      {VOICES.map((v) => (
        <Row key={v.id} role="radio" checked={v.id === choice} title={v.title} onPress={() => pick(v.id)}
          end={v.id === choice ? <Icon name="check" size={22} color={l.ink} bold /> : <View style={{ width: 22 }} />} />
      ))}
    </View>
  );
}

const styles = StyleSheet.create({
  words: { marginTop: 18, gap: 6, minHeight: 78, alignItems: 'center', maxWidth: 330 },
  badge: { borderWidth: 3, borderRadius: 17 },
  row: { minHeight: 56, flexDirection: 'row', alignItems: 'center', gap: 14, paddingHorizontal: 24, paddingVertical: 12, borderBottomWidth: StyleSheet.hairlineWidth },
});
