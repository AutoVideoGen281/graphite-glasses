import { LinearGradient } from 'expo-linear-gradient';
import { useEffect, useRef, useState } from 'react';
import { Animated, Easing, Keyboard, KeyboardAvoidingView, Linking, Pressable, ScrollView, ScrollViewInstance, StyleSheet, TextInput, View } from 'react-native';

import { refreshAccount, useAccount, useConnect } from './account';
import { USAGE } from './graphite';
import { BAR, Busy, Button, ChatGPTLogo, FadeIn, Frost, Icon, RoundButton, Text, TextButton, type, useFit, useLook } from './look';
import { Chat, Turn } from './useChat';

export function ChatScreen({ chat, onBack, onChats }: { chat: Chat; onBack: () => void; onChats: () => void }) {
  const l = useLook();
  const { top, bottom } = useFit();
  const [text, setText] = useState('');
  const [typing, setTyping] = useState(false);
  const list = useRef<ScrollViewInstance>(null);
  const atEnd = useRef(true);
  const ready = text.trim().length > 0 && !chat.busy;
  const account = useAccount();
  // A question that waits for ChatGPT. Nothing else can be asked until it is connected.
  const last = chat.turns[chat.turns.length - 1];
  const unanswered = last?.problem === 'signIn' || last?.problem === 'planOff' ? last : undefined;
  const connection = useConnect(() => { if (unanswered) chat.send(unanswered.question, unanswered.id); });
  const locked = !!account && (!account.planOn || !!unanswered);

  useEffect(() => {
    const a = Keyboard.addListener('keyboardDidShow', () => { setTyping(true); list.current?.scrollToEnd({ animated: true }); });
    const b = Keyboard.addListener('keyboardDidHide', () => setTyping(false));
    return () => { a.remove(); b.remove(); };
  }, []);

  // It can change after every answer: they may sign in here, or the sign-in may have ended.
  useEffect(() => { refreshAccount(); }, [chat.busy]);
  useEffect(() => { if (locked) Keyboard.dismiss(); }, [locked]);

  const send = () => {
    if (!ready) return;
    atEnd.current = true;
    chat.send(text.trim());
    setText('');
  };

  return (
    <KeyboardAvoidingView behavior="padding" style={{ flex: 1 }}>
      <ScrollView ref={list} keyboardDismissMode="interactive" keyboardShouldPersistTaps="handled" showsVerticalScrollIndicator={false}
        contentContainerStyle={{ flexGrow: 1, justifyContent: 'flex-end', paddingTop: top + 76, paddingHorizontal: 24, paddingBottom: 24, gap: 36 }}
        scrollEventThrottle={32}
        onScroll={({ nativeEvent: e }) => { atEnd.current = e.contentOffset.y + e.layoutMeasurement.height > e.contentSize.height - 80; }}
        onContentSizeChange={() => { if (atEnd.current) list.current?.scrollToEnd({ animated: !chat.busy }); }}>
        {chat.turns.length === 0 && account && <FadeIn key={locked ? 'locked' : 'open'} delay={150}><Text size={30} weight={500} tight={-0.035} line={1.12}>{locked ? 'Connect ChatGPT\nto ask anything' : 'What do you\nwant to know?'}</Text></FadeIn>}
        {chat.turns.map((t) => <TurnView key={t.id} turn={t} last={t === last} onAgain={() => { if (!chat.busy) chat.send(t.question, t.id); }} />)}
      </ScrollView>

      <View style={{ paddingHorizontal: 20, paddingBottom: typing ? 10 : bottom }}>
        {!account ? <View style={{ height: BAR }} /> : locked ? <FadeIn key="connect" style={{ gap: 18 }}>
          <Text mute accessibilityLiveRegion="polite" style={{ marginHorizontal: 4 }}>
            {connection.waiting ? 'Finish in your browser, then come back.' : connection.why ?? (account.signedIn && !account.planOn
              ? 'You’re signed in. Graphite still needs your OK to use your ChatGPT plan.' : 'Answers use your own Plus or Pro plan.')}
          </Text>
          <FadeIn key={connection.waiting ? 'waiting' : 'button'} ms={280}>
            {connection.waiting ? <Busy title="Waiting" onCancel={connection.cancel} /> : <Button logo title="Continue with ChatGPT" onPress={connection.connect} />}
          </FadeIn>
        </FadeIn> : <FadeIn key="ask">
        <View style={styles.plan}>
          <ChatGPTLogo size={15} color={l.mute} />
          <Text size={13} mute style={{ flex: 1 }}>Using ChatGPT plan</Text>
          <Text size={13} weight={500} accessibilityRole="link" onPress={() => Linking.openURL(USAGE)} suppressHighlighting style={{ paddingVertical: 12 }}>Manage usage</Text>
        </View>
        <Frost style={styles.bar}>
          <TextInput value={text} onChangeText={setText} autoFocus={chat.turns.length === 0} multiline placeholder={chat.turns.length ? 'Ask more' : 'Ask anything'} placeholderTextColor={l.mute}
            accessibilityLabel="Your question" maxFontSizeMultiplier={1.3} selectionColor={l.ink} keyboardAppearance={l.dark ? 'dark' : 'light'}
            style={[type(l, { size: 16, line: 1.35 }), styles.input]} />
          <Pressable accessibilityRole="button" accessibilityLabel={chat.busy ? 'Stop' : 'Send'} disabled={!ready && !chat.busy} onPress={chat.busy ? chat.stop : send}
            style={({ pressed }) => [styles.send, { backgroundColor: l.full, opacity: !ready && !chat.busy ? 0.35 : pressed ? 0.8 : 1 }]}>
            {chat.busy ? <View style={{ width: 13, height: 13, borderRadius: 3, backgroundColor: l.onFull }} /> : <Icon name="send" color={l.onFull} size={20} />}
          </Pressable>
        </Frost>
        </FadeIn>}
      </View>

      <LinearGradient pointerEvents="none" colors={[l.bg, l.clear]} locations={[0.55, 1]} style={{ position: 'absolute', left: 0, right: 0, top: 0, height: top + 76 }} />
      <View style={{ position: 'absolute', left: 16, top: top + 4 }}><RoundButton label="Back" onPress={() => { Keyboard.dismiss(); onBack(); }}><Icon name="back" /></RoundButton></View>
      <View style={{ position: 'absolute', right: 16, top: top + 4, flexDirection: 'row', gap: 10 }}>
        {chat.chats.length > 0 && <RoundButton label="Chats" onPress={() => { Keyboard.dismiss(); onChats(); }}><Icon name="chats" /></RoundButton>}
        {chat.turns.length > 0 && <RoundButton label="New chat" onPress={() => { chat.clear(); setText(''); }}><Icon name="new" /></RoundButton>}
      </View>
    </KeyboardAvoidingView>
  );
}

function TurnView({ turn: t, last, onAgain }: { turn: Turn; last: boolean; onAgain: () => void }) {
  return (
    <FadeIn style={{ gap: 14 }}>
      <Text accessibilityRole="header" selectable size={t.question.length > 120 ? 20 : 28} weight={500} tight={t.question.length > 120 ? -0.015 : -0.035} line={t.question.length > 120 ? 1.3 : 1.14}>{t.question}</Text>
      {t.answer ? <Text selectable size={17} line={1.5}>{t.answer.trim()}</Text> : t.state === 'asking' ? <Thinking /> : t.state === 'done' ? <Text mute>Stopped</Text> : null}
      {t.state === 'problem' && <Trouble turn={t} last={last} onAgain={onAgain} />}
    </FadeIn>
  );
}

/** The glasses' light, breathing while ChatGPT thinks. */
function Thinking() {
  const l = useLook();
  const v = useRef(new Animated.Value(0.25)).current;
  useEffect(() => {
    const to = (toValue: number) => Animated.timing(v, { toValue, duration: 620, easing: Easing.inOut(Easing.quad), useNativeDriver: true });
    const a = Animated.loop(Animated.sequence([to(1), to(0.25)]));
    a.start();
    return () => a.stop();
  }, [v]);
  return <View accessible accessibilityLabel="ChatGPT is thinking" style={{ height: 26, justifyContent: 'center' }}><Animated.View style={{ width: 10, height: 10, borderRadius: 5, backgroundColor: l.ink, opacity: v }} /></View>;
}

function Trouble({ turn: t, last, onAgain }: { turn: Turn; last: boolean; onAgain: () => void }) {
  const says = ({
    signIn: 'Waiting for ChatGPT to be connected.',
    planOff: 'Waiting for ChatGPT to be connected.',
    limit: 'You reached a usage limit. It can be your plan’s limit or the one for Graphite.',
    offline: t.answer ? 'The connection was lost before the end.' : 'There’s no internet. Check your connection.',
    busy: 'ChatGPT isn’t answering right now. Try again in a minute.',
  } as Record<string, string>)[t.problem ?? ''] ?? t.message ?? 'Something went wrong. Try again.';
  const again = last && !['signIn', 'planOff', 'limit', 'notAllowed'].includes(t.problem ?? '');
  return (
    <View style={{ gap: 14 }} accessibilityLiveRegion="polite">
      <Text mute>{says}</Text>
      {last && t.problem === 'limit' && <Button title="Manage usage" onPress={() => Linking.openURL(USAGE)} />}
      {again && <View style={{ alignSelf: 'flex-start', marginTop: -10 }}><TextButton line size={16} title="Try again" onPress={onAgain} /></View>}
    </View>
  );
}

const styles = StyleSheet.create({
  plan: { flexDirection: 'row', alignItems: 'center', gap: 8, paddingHorizontal: 6 },
  bar: { minHeight: BAR, borderRadius: BAR / 2, flexDirection: 'row', alignItems: 'flex-end', paddingLeft: 23, paddingRight: 6, paddingVertical: 6 },
  input: { flex: 1, maxHeight: 132, paddingTop: 11, paddingBottom: 11, textAlignVertical: 'center', includeFontPadding: false },
  send: { width: 44, height: 44, borderRadius: 22, alignItems: 'center', justifyContent: 'center', marginLeft: 8 },
});
