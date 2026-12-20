import { useCallback, useEffect, useRef, useState } from 'react';
import { Animated, BackHandler, Easing, Image, Linking, View } from 'react-native';
import { LinearGradient } from 'expo-linear-gradient';

import { signIn } from './account';
import { Graphite, USAGE } from './graphite';
import { Busy, Button, ChatGPTLogo, Icon, Ping, RoundButton, Screens, Text, TextButton, Title, useFit, useLook } from './look';
import { Pairing } from './Pairing';
import { Corner, Picture, PICTURE_TOP, Place, Words } from './setup-parts';

type Step = 'start' | 'pair' | 'nothing' | 'chatgpt' | 'browser' | 'done' | 'planOff';

export function Setup({ onDone }: { onDone: () => void }) {
  const [step, setStep] = useState<Step>('start');
  const [why, setWhy] = useState<string>();
  const attempt = useRef(0);

  const connect = useCallback(async () => {
    const mine = ++attempt.current;
    setWhy(undefined);
    setStep('browser');
    const r = await signIn();
    // They went back, or opened the page again.
    if (mine !== attempt.current) return;
    setWhy(r.why);
    setStep(r.ok ? 'done' : r.planOff ? 'planOff' : 'chatgpt');
  }, []);
  const leave = useCallback(() => {
    attempt.current++;
    Graphite.cancelSignIn();
    setStep('chatgpt');
  }, []);
  const afterPairing = useCallback(async () => {
    const a = await Graphite.account();
    setStep(a.planOn ? 'done' : a.signedIn ? 'planOff' : 'chatgpt');
  }, []);
  const nothing = useCallback(() => setStep('nothing'), []);

  useEffect(() => {
    const s = BackHandler.addEventListener('hardwareBackPress', () => {
      if (step === 'browser') leave();
      else if (step === 'pair' || step === 'nothing') { Graphite.stopGlasses(); setStep('start'); }
      else return false;
      return true;
    });
    return () => s.remove();
  }, [step, leave]);

  return (
    <Screens name={step}>
      {step === 'start' && <Start onNext={() => setStep('pair')} />}
      {step === 'pair' && <Pairing onPaired={afterPairing} onNothing={nothing} />}
      {step === 'nothing' && <Nothing onAgain={() => setStep('pair')} onSkip={afterPairing} />}
      {step === 'chatgpt' && <Connect onNext={connect} onSkip={onDone} why={why} />}
      {step === 'browser' && <Browser onBack={leave} onAgain={connect} />}
      {step === 'done' && <Done onNext={onDone} />}
      {step === 'planOff' && <PlanOff onNext={connect} onSkip={onDone} />}
    </Screens>
  );
}

function Start({ onNext }: { onNext: () => void }) {
  const l = useLook();
  const { s, height } = useFit();
  return (
    <View style={{ flex: 1 }}>
      <Text weight={600} size={99 * s} tight={-0.062} line={1.2} allowFontScaling={false} numberOfLines={1} importantForAccessibility="no" accessibilityElementsHidden
        style={{ position: 'absolute', left: -20, right: -20, top: PICTURE_TOP * height + 84 * s, textAlign: 'center', color: l.word }}>Graphite</Text>
      <Picture source={l.start} label="Black Graphite smart glasses" />
      <Words><Title>{'Photos, video and\nanswers, hands free.'}</Title></Words>
      <Place><Button title="Set up your glasses" onPress={onNext} /></Place>
    </View>
  );
}

function Nothing({ onAgain, onSkip }: { onAgain: () => void; onSkip: () => void }) {
  const l = useLook();
  return (
    <View style={{ flex: 1 }}>
      <Picture source={l.lost} label="The glasses from behind, with no light" />
      <Corner><TextButton title="Skip" onPress={onSkip} /></Corner>
      <Words><Title>No glasses nearby</Title><Text mute>Charge them for a minute, open the arms and try again.</Text></Words>
      <Place><Button title="Try again" onPress={onAgain} /></Place>
    </View>
  );
}

function Connect({ onNext, onSkip, why }: { onNext: () => void; onSkip: () => void; why?: string }) {
  const l = useLook();
  return (
    <View style={{ flex: 1 }}>
      <Picture source={l.gpt} label="The glasses turned to their other side" />
      <Corner><TextButton title="Skip" onPress={onSkip} /></Corner>
      <Words>
        <Title>Connect ChatGPT</Title>
        <Text mute={!why} accessibilityLiveRegion="polite">
          {why ?? 'Answers use your own Plus or Pro plan. ChatGPT gets only the questions you send.'}
        </Text>
      </Words>
      <Place><Button logo title="Continue with ChatGPT" onPress={onNext} /></Place>
    </View>
  );
}

function Browser({ onBack, onAgain }: { onBack: () => void; onAgain: () => void }) {
  const l = useLook();
  const { s, height, top } = useFit();
  return (
    <View style={{ flex: 1 }}>
      <Picture source={l.wait} label="Only the small light on the glasses is on" />
      <Ping x={235 * s} y={PICTURE_TOP * height + 185 * s} />
      <View style={{ position: 'absolute', left: 16, top: top + 4 }}><RoundButton label="Back" onPress={onBack}><Icon name="back" /></RoundButton></View>
      <Words>
        <Title>Finish in your browser</Title>
        <Text mute>This screen moves on by itself.</Text>
        <View style={{ alignSelf: 'flex-start', marginBottom: -10 }}><TextButton line size={16} title="Open the page again" onPress={onAgain} /></View>
      </Words>
      <Place><Busy title="Waiting for ChatGPT" /></Place>
    </View>
  );
}

/** The glasses at the top of the screen. With `lamp`, the light over them flickers and then stays on. */
export function Stage({ lamp }: { lamp?: boolean }) {
  const l = useLook();
  const { s, width } = useFit();
  const v = useRef(new Animated.Value(lamp ? 0 : 1)).current;
  // On the home screen the glasses fade out behind the battery. Here they can be seen whole.
  const [fade, end] = lamp ? [305, 428] : [236, 393];
  useEffect(() => {
    if (!lamp) return;
    const to = (toValue: number, duration: number) => Animated.timing(v, { toValue, duration, easing: Easing.out(Easing.quad), useNativeDriver: true });
    Animated.sequence([Animated.delay(300), to(0.5, 300), to(0.16, 130), to(0.62, 300), to(1, 1400)]).start();
  }, [lamp, v]);
  return (
    <Animated.View style={{ position: 'absolute', left: 0, top: 0, width, height: 430 * s, opacity: v }}>
      <Image source={l.home} fadeDuration={0} style={{ width, height: 430 * s }} accessible accessibilityRole="image" accessibilityLabel="Your glasses" />
      <LinearGradient colors={[l.clear, l.bg]} style={{ position: 'absolute', left: 0, right: 0, top: fade * s, height: (end - fade + 1) * s }} />
      <View style={{ position: 'absolute', left: 0, right: 0, top: end * s, bottom: 0, backgroundColor: l.bg }} />
    </Animated.View>
  );
}

function Done({ onNext }: { onNext: () => void }) {
  const l = useLook();
  return (
    <View style={{ flex: 1 }}>
      <Stage lamp />
      <Words>
        <View style={{ marginBottom: 8 }}><ChatGPTLogo size={26} color={l.ink} /></View>
        <Title>{'You’re using your\nChatGPT plan'}</Title>
        <Text mute>
          Questions from Graphite count toward it.{' '}
          <Text accessibilityRole="link" style={{ textDecorationLine: 'underline' }} onPress={() => Linking.openURL(USAGE)}>Manage usage</Text>
        </Text>
      </Words>
      <Place><Button title="Got it" onPress={onNext} /></Place>
    </View>
  );
}

function PlanOff({ onNext, onSkip }: { onNext: () => void; onSkip: () => void }) {
  const l = useLook();
  return (
    <View style={{ flex: 1 }}>
      <Picture source={l.wait} label="Only the small light on the glasses is on" />
      <Corner><TextButton title="Skip" onPress={onSkip} /></Corner>
      <Words><Title>{'Your ChatGPT plan\nisn’t turned on'}</Title><Text mute>You’re signed in. Graphite still needs your OK to use the plan.</Text></Words>
      <Place><Button logo title="Continue with ChatGPT" onPress={onNext} /></Place>
    </View>
  );
}
