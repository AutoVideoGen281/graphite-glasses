import * as ImagePicker from 'expo-image-picker';
import { LinearGradient } from 'expo-linear-gradient';
import { useEffect, useRef, useState } from 'react';
import { Alert, Animated, Easing, Image, Keyboard, KeyboardAvoidingView, Linking, Pressable, ScrollView, ScrollViewInstance, StyleSheet, TextInput, View } from 'react-native';

import { refreshAccount, useAccount, useConnect } from './account';
import { ChatFile, Graphite, USAGE } from './graphite';
import { BAR, Busy, Button, ChatGPTLogo, FadeIn, Frost, Icon, RoundButton, Spinner, Text, TextButton, type, useFit, useLook } from './look';
import { Chat, Draft, Turn } from './useChat';

/** At most this many photos and videos in one question. Telegram sends up to 10 together. */
const MOST = 6;

/** Lets the person pick photos and videos. */
async function pick(room: number) {
  const r = await ImagePicker.launchImageLibraryAsync({
    mediaTypes: ['images', 'videos'], allowsMultipleSelection: room > 1, selectionLimit: room, quality: 1,
    preferredAssetRepresentationMode: ImagePicker.UIImagePickerPreferredAssetRepresentationMode.Compatible,
  });
  return r.canceled ? [] : r.assets.slice(0, room);
}

/** Copies a picked file into the app without where it was taken, so it stays with the chat. Null if that can't be done. */
async function keep(a: ImagePicker.ImagePickerAsset): Promise<ChatFile | null> {
  const uri = await Graphite.keepFile(a.uri).catch(() => null);
  return uri ? { uri, kind: a.type === 'video' ? 'video' : 'photo', width: a.width, height: a.height, duration: (a.duration ?? 0) / 1000 } : null;
}

export function ChatScreen({ chat, onBack, onChats }: { chat: Chat; onBack: () => void; onChats: () => void }) {
  const l = useLook();
  const { top, bottom } = useFit();
  const [text, setText] = useState('');
  const [files, setFiles] = useState<ChatFile[]>([]);
  /** Picked files still being copied. */
  const [adding, setAdding] = useState(0);
  const [typing, setTyping] = useState(false);
  const list = useRef<ScrollViewInstance>(null);
  const atEnd = useRef(true);
  const ready = (text.trim().length > 0 || files.length > 0) && !chat.busy && adding === 0;
  const account = useAccount();
  // A question that waits for ChatGPT. Nothing else can be asked until it is connected.
  const last = chat.turns[chat.turns.length - 1];
  const unanswered = last?.problem === 'signIn' || last?.problem === 'planOff' ? last : undefined;
  const connection = useConnect(() => { if (unanswered) chat.send(unanswered.question, unanswered.files, unanswered.id); });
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
    chat.send(text.trim(), files);
    setText('');
    setFiles([]);
  };
  const attach = async () => {
    const picked = await pick(MOST - files.length);
    if (!picked.length) return;
    setAdding(picked.length);
    const kept = await Promise.all(picked.map(keep));
    setAdding(0);
    const good = kept.filter((f): f is ChatFile => !!f);
    if (good.length) setFiles((f) => [...f, ...good].slice(0, MOST));
    const lost = picked.length - good.length;
    if (lost) {
      Alert.alert(lost === picked.length && lost === 1 ? 'Couldn’t attach it' : `Couldn’t attach ${lost} of them`,
        'Graphite takes out where photos and videos were taken before they go anywhere, and couldn’t for this file. Try another one.');
    }
  };

  return (
    <KeyboardAvoidingView behavior="padding" style={{ flex: 1 }}>
      <ScrollView ref={list} keyboardDismissMode="interactive" keyboardShouldPersistTaps="handled" showsVerticalScrollIndicator={false}
        contentContainerStyle={{ flexGrow: 1, justifyContent: 'flex-end', paddingTop: top + 76, paddingHorizontal: 24, paddingBottom: 24, gap: 36 }}
        scrollEventThrottle={32}
        onScroll={({ nativeEvent: e }) => { atEnd.current = e.contentOffset.y + e.layoutMeasurement.height > e.contentSize.height - 80; }}
        onContentSizeChange={() => { if (atEnd.current) list.current?.scrollToEnd({ animated: !chat.busy }); }}>
        {chat.turns.length === 0 && account && <FadeIn key={locked ? 'locked' : 'open'} delay={150}><Text size={30} weight={500} tight={-0.035} line={1.12}>{locked ? 'Connect ChatGPT\nto ask anything' : 'What do you\nwant to know?'}</Text></FadeIn>}
        {chat.turns.map((t) => <TurnView key={t.id} turn={t} last={t === last} onAgain={() => { if (!chat.busy) chat.send(t.question, t.files, t.id); }}
          onSend={chat.sendDraft} onCancel={chat.cancelDraft} />)}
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
        {files.length + adding > 0 && <ScrollView horizontal showsHorizontalScrollIndicator={false} keyboardShouldPersistTaps="handled" contentContainerStyle={styles.tray}>
          {files.map((f, i) => (
            <View key={f.uri}>
              <Thumb file={f} size={64} />
              <Pressable accessibilityRole="button" accessibilityLabel={`Remove ${f.kind} ${i + 1}`} hitSlop={8} onPress={() => setFiles((all) => all.filter((x) => x !== f))}
                style={[styles.remove, { backgroundColor: l.full, borderColor: l.bg }]}>
                <Icon name="close" size={14} color={l.onFull} bold />
              </Pressable>
            </View>
          ))}
          {Array.from({ length: adding }, (_, i) => (
            <View key={`adding-${i}`} accessible accessibilityLabel="Adding" style={[styles.adding, { backgroundColor: l.solid, borderColor: l.line }]}>
              <Spinner />
            </View>
          ))}
        </ScrollView>}
        <Frost style={styles.bar}>
          <Pressable accessibilityRole="button" accessibilityLabel="Attach photos or videos" disabled={files.length + adding >= MOST} onPress={attach} hitSlop={4}
            style={({ pressed }) => [styles.attach, { opacity: files.length + adding >= MOST ? 0.35 : pressed ? 0.6 : 1 }]}>
            <Icon name="new" size={22} color={l.ink} />
          </Pressable>
          <TextInput value={text} onChangeText={setText} autoFocus={chat.turns.length === 0} multiline placeholder={files.length ? 'Add a message' : chat.turns.length ? 'Ask more' : 'Ask anything'} placeholderTextColor={l.mute}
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

function TurnView({ turn: t, last, onAgain, onSend, onCancel }: { turn: Turn; last: boolean; onAgain: () => void; onSend: (id: string) => void; onCancel: (id: string) => void }) {
  return (
    <FadeIn style={{ gap: 14 }}>
      {!!t.files?.length && <View style={styles.files}>{t.files.map((f) => <Thumb key={f.uri} file={f} size={t.files!.length > 2 ? 72 : 112} />)}</View>}
      {!!t.question && <Text accessibilityRole="header" selectable size={t.question.length > 120 ? 20 : 28} weight={500} tight={t.question.length > 120 ? -0.015 : -0.035} line={t.question.length > 120 ? 1.3 : 1.14}>{t.question}</Text>}
      {t.answer ? <Text selectable size={17} line={1.5}>{t.answer.trim()}</Text> : t.state === 'asking' && !t.drafts?.length ? <Thinking /> : t.state === 'done' && !t.drafts?.length ? <Text mute>Stopped</Text> : null}
      {t.drafts?.map((d) => <DraftCard key={d.id} draft={d} onSend={() => onSend(d.id)} onCancel={() => onCancel(d.id)} />)}
      {t.state === 'asking' && !!t.drafts?.length && !t.answer && <Thinking />}
      {t.state === 'problem' && <Trouble turn={t} last={last} onAgain={onAgain} />}
    </FadeIn>
  );
}

/** A photo, or a video's first frame isn't shown: a dark tile with its length. */
function Thumb({ file: f, size }: { file: { uri: string; kind: 'photo' | 'video'; duration?: number }; size: number }) {
  const l = useLook();
  const label = f.kind === 'video' ? `Video${f.duration ? `, ${Math.round(f.duration)} seconds` : ''}` : 'Photo';
  return (
    <View accessible accessibilityLabel={label} style={{ width: size, height: size, borderRadius: 14, overflow: 'hidden', backgroundColor: l.solid, borderWidth: StyleSheet.hairlineWidth, borderColor: l.line }}>
      {f.kind === 'photo' ? <Image source={{ uri: f.uri }} style={StyleSheet.absoluteFill} resizeMode="cover" /> : (
        <View style={[StyleSheet.absoluteFill, { alignItems: 'center', justifyContent: 'center', gap: 2 }]}>
          <Icon name="play" size={size > 70 ? 30 : 24} color={l.ink} />
          {!!f.duration && <Text size={12} mute>{`${Math.floor(f.duration / 60)}:${String(Math.round(f.duration) % 60).padStart(2, '0')}`}</Text>}
        </View>
      )}
    </View>
  );
}

/** A Telegram message ChatGPT prepared. Nothing goes out until the person taps Send here. */
function DraftCard({ draft: d, onSend, onCancel }: { draft: Draft; onSend: () => void; onCancel: () => void }) {
  const l = useLook();
  const expired = d.state === 'failed' && d.message?.startsWith('This message expired');
  return (
    <FadeIn>
      <Frost style={{ borderRadius: 24, padding: 18, gap: 14, opacity: d.state === 'canceled' ? 0.6 : 1 }}>
        <View style={{ flexDirection: 'row', alignItems: 'center', gap: 10 }}>
          <Icon name="plane" size={20} color={l.mute} />
          <Text size={14} mute style={{ flex: 1 }} numberOfLines={1}>Telegram {d.kind === 'group' ? 'group' : 'message'} to <Text size={14} weight={500}>{d.to}</Text></Text>
        </View>
        {!!d.text && <Text selectable size={17} line={1.45}>{d.text}</Text>}
        {d.files.length > 0 && <View style={styles.files}>{d.files.map((f) => <Thumb key={f.uri} file={f} size={56} />)}</View>}
        <View accessibilityLiveRegion="polite">
          {d.state === 'waiting' ? (
            <View style={{ gap: 4 }}>
              <Button title="Send" onPress={onSend} />
              <View style={{ alignSelf: 'center' }}><TextButton title="Cancel" onPress={onCancel} /></View>
            </View>
          ) : d.state === 'sending' ? (
            <View style={styles.state}><View style={{ marginLeft: -10, marginVertical: -10 }}><Spinner /></View><Text mute>Sending</Text></View>
          ) : d.state === 'sent' ? (
            <View style={styles.state}><Icon name="check" size={20} color={l.ink} bold /><Text weight={500}>Sent</Text></View>
          ) : d.state === 'queued' ? (
            <Text mute>On its way. Telegram will finish sending it when there’s a connection.</Text>
          ) : d.state === 'canceled' ? (
            <Text mute>{d.message ?? 'Canceled. It wasn’t sent.'}</Text>
          ) : (
            <View style={{ gap: 4 }}>
              <Text mute>{d.message ?? 'It wasn’t sent.'}</Text>
              {!expired && <View style={{ alignSelf: 'flex-start' }}><TextButton line size={16} title="Try again" onPress={onSend} /></View>}
            </View>
          )}
        </View>
      </Frost>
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
  bar: { minHeight: BAR, borderRadius: BAR / 2, flexDirection: 'row', alignItems: 'flex-end', paddingLeft: 6, paddingRight: 6, paddingVertical: 6 },
  attach: { width: 44, height: 44, borderRadius: 22, alignItems: 'center', justifyContent: 'center', marginRight: 2 },
  tray: { gap: 10, paddingHorizontal: 4, paddingTop: 8, paddingBottom: 12 },
  remove: { position: 'absolute', top: -6, right: -6, width: 24, height: 24, borderRadius: 12, borderWidth: 2, alignItems: 'center', justifyContent: 'center' },
  files: { flexDirection: 'row', flexWrap: 'wrap', gap: 8 },
  adding: { width: 64, height: 64, borderRadius: 14, borderWidth: StyleSheet.hairlineWidth, alignItems: 'center', justifyContent: 'center' },
  state: { flexDirection: 'row', alignItems: 'center', gap: 10, minHeight: 24 },
  input: { flex: 1, maxHeight: 132, paddingTop: 11, paddingBottom: 11, textAlignVertical: 'center', includeFontPadding: false },
  send: { width: 44, height: 44, borderRadius: 22, alignItems: 'center', justifyContent: 'center', marginLeft: 8 },
});
