import { useEffect, useState } from 'react';
import { Alert, KeyboardAvoidingView, ScrollView, StyleSheet, TextInput, View } from 'react-native';

import { Graphite, Telegram, TelegramState } from './graphite';
import { Busy, Button, FadeIn, Frost, Icon, RoundButton, Text, TextButton, Title, type, useFit, useLook } from './look';
import { useTelegram } from './telegram';

/** Connecting the person's own Telegram account, step by step, the way Telegram's own apps sign in. */
export function TelegramScreen({ onBack }: { onBack: () => void }) {
  const l = useLook();
  const { top, bottom } = useFit();
  const t = useTelegram();
  const [value, setValue] = useState('');
  const [problem, setProblem] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  // Each step starts empty.
  useEffect(() => { setValue(t.state === 'phone' ? t.phone ?? '' : ''); setProblem(null); }, [t.state]);

  const enter = async () => {
    if (!value.trim() || busy) return;
    setBusy(true);
    setProblem(await Graphite.telegramEnter(t.state, value));
    setBusy(false);
  };
  const again = async () => { await Graphite.disconnectTelegram(); Graphite.connectTelegram(); };
  const disconnect = () => Alert.alert('Disconnect Telegram?', 'Graphite signs out of Telegram on this phone. Your chats stay in Telegram.', [
    { text: 'Cancel', style: 'cancel' },
    { text: 'Disconnect', style: 'destructive', onPress: () => { Graphite.disconnectTelegram(); } },
  ]);

  const step = STEPS[t.state];
  const asks = step.input;
  return (
    <KeyboardAvoidingView behavior="padding" style={{ flex: 1 }}>
      <ScrollView keyboardShouldPersistTaps="handled" showsVerticalScrollIndicator={false} contentContainerStyle={{ flexGrow: 1, paddingTop: top + 72, paddingBottom: bottom + 24, paddingHorizontal: 24 }}>
        <View style={{ alignItems: 'center' }}>
          <Frost style={{ width: 88, height: 88, borderRadius: 44, alignItems: 'center', justifyContent: 'center' }}>
            <Icon name={t.state === 'connected' ? 'check' : 'plane'} size={38} color={t.state === 'connected' ? l.ink : l.mute} bold={t.state === 'connected'} />
          </Frost>
        </View>
        <FadeIn key={t.state} ms={320} style={{ marginTop: 22, gap: 8, alignItems: 'center' }}>
          <Title size={24} style={{ textAlign: 'center' }}>{step.title}</Title>
          <Text mute size={15} accessibilityLiveRegion="polite" style={{ textAlign: 'center', maxWidth: 330 }}>{step.says(t)}</Text>
        </FadeIn>

        <FadeIn key={`do-${t.state}`} ms={280} style={{ marginTop: 28, gap: 14 }}>
          {asks && <>
            <Frost style={styles.field}>
              <TextInput value={value} onChangeText={(v) => { setValue(v); setProblem(null); }} onSubmitEditing={enter} autoFocus
                placeholder={asks.placeholder} placeholderTextColor={l.mute} accessibilityLabel={step.title}
                keyboardType={asks.keyboard} secureTextEntry={asks.secret} textContentType={asks.content} autoComplete={asks.complete}
                autoCapitalize="none" autoCorrect={false} returnKeyType="go" selectionColor={l.ink} keyboardAppearance={l.dark ? 'dark' : 'light'}
                maxFontSizeMultiplier={1.3} style={[type(l, { size: 18 }), styles.input]} />
            </Frost>
            {!!problem && <Text accessibilityLiveRegion="assertive" style={{ marginHorizontal: 4 }}>{problem}</Text>}
            {busy ? <Busy title="Checking" /> : <Button title="Continue" onPress={enter} />}
          </>}
          {t.state === 'off' && <Button title="Connect Telegram" onPress={() => Graphite.connectTelegram()} />}
          {(t.state === 'starting' || t.state === 'leaving') && <Busy title={t.state === 'leaving' ? 'Signing out' : 'Starting Telegram'} />}
          {t.state === 'noAccount' && <Button title="Use another number" onPress={again} />}
          {['code', 'password', 'email', 'emailCode'].includes(t.state) && !busy &&
            <View style={{ alignSelf: 'center' }}><TextButton title="Use another number" onPress={again} /></View>}
          {t.state === 'phone' && !busy && <View style={{ alignSelf: 'center' }}><TextButton title="Cancel" onPress={() => { Graphite.disconnectTelegram(); }} /></View>}
          {t.state === 'connected' && <>
            <Frost style={{ borderRadius: 24, padding: 18, gap: 8 }}>
              <Text size={14} mute>Try asking in the chat</Text>
              <Text size={17} line={1.4}>“Tell Sara on Telegram I’m running late.”</Text>
              <Text size={17} line={1.4}>“Send these photos to the family group.”</Text>
            </Frost>
            <View style={{ alignSelf: 'center', marginTop: 8 }}><TextButton title="Disconnect Telegram" onPress={disconnect} /></View>
          </>}
        </FadeIn>
      </ScrollView>

      <View style={{ position: 'absolute', left: 0, right: 0, top: 0, height: top + 56, backgroundColor: l.bg }} />
      <View pointerEvents="none" style={{ position: 'absolute', left: 70, right: 70, top: top + 4, height: 44, alignItems: 'center', justifyContent: 'center' }}>
        <Text accessibilityRole="header" size={17} weight={500} maxFontSizeMultiplier={1.3}>Telegram</Text>
      </View>
      <View style={{ position: 'absolute', left: 16, top: top + 4 }}><RoundButton label="Back" onPress={onBack}><Icon name="back" /></RoundButton></View>
    </KeyboardAvoidingView>
  );
}

type Input = {
  placeholder: string; keyboard: 'phone-pad' | 'number-pad' | 'email-address' | 'default'; secret?: boolean;
  content?: 'telephoneNumber' | 'oneTimeCode' | 'password' | 'emailAddress'; complete?: 'tel' | 'one-time-code' | 'current-password' | 'email';
};
const where = (t: Telegram) => ({
  app: `Telegram sent it to your Telegram app${t.phone ? `, for ${t.phone}` : ''}. Look on your other devices too.`,
  sms: `Telegram sent it by SMS to ${t.phone ?? 'your number'}.`,
  call: `Telegram is calling ${t.phone ?? 'your number'} to tell you the code.`,
  fragment: 'Find it on fragment.com, where your number is registered.',
  email: 'Telegram sent it to your email.',
} as Record<string, string>)[t.hint ?? 'app'] ?? 'Telegram sent it to your Telegram app.';

/** What each step says and asks for. */
const STEPS: Record<TelegramState, { title: string; says: (t: Telegram) => string; input?: Input }> = {
  unavailable: { title: 'Telegram isn’t in this build', says: () => 'This version of Graphite was built without its Telegram app ID, so it can’t connect yet.' },
  off: { title: 'Send Telegram messages by asking', says: () => 'Graphite uses your own Telegram account, right on this phone. You always see a message and tap Send before it goes.' },
  starting: { title: 'Connecting to Telegram', says: () => 'This takes a moment.' },
  phone: {
    title: 'Your phone number', says: () => 'The number of your Telegram account, starting with + and the country code.',
    input: { placeholder: '+1 555 123 4567', keyboard: 'phone-pad', content: 'telephoneNumber', complete: 'tel' },
  },
  code: { title: 'Enter the code', says: where, input: { placeholder: 'Code', keyboard: 'number-pad', content: 'oneTimeCode', complete: 'one-time-code' } },
  password: {
    title: 'Your cloud password', says: (t) => `Your account has two-step verification.${t.hint ? ` Hint: ${t.hint}` : ''}`,
    input: { placeholder: 'Password', keyboard: 'default', secret: true, content: 'password', complete: 'current-password' },
  },
  email: {
    title: 'Your email', says: () => 'Telegram asks for an email address to protect this account.',
    input: { placeholder: 'name@example.com', keyboard: 'email-address', content: 'emailAddress', complete: 'email' },
  },
  emailCode: { title: 'Enter the code', says: where, input: { placeholder: 'Code', keyboard: 'number-pad', content: 'oneTimeCode', complete: 'one-time-code' } },
  noAccount: { title: 'No Telegram account', says: (t) => `There’s no Telegram account for ${t.phone ?? 'this number'}. Create one in the Telegram app first, then come back.` },
  connected: { title: 'Telegram is connected', says: (t) => [t.name, t.phone].filter(Boolean).join(' · ') || 'Graphite can prepare messages for you.' },
  leaving: { title: 'Disconnecting', says: () => 'Graphite is signing out of Telegram on this phone.' },
};

const styles = StyleSheet.create({
  field: { minHeight: 58, borderRadius: 29, paddingHorizontal: 22, justifyContent: 'center' },
  input: { paddingVertical: 14, includeFontPadding: false },
});
