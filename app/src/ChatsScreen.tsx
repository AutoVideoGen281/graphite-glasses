import { Alert, Pressable, ScrollView, StyleSheet, View } from 'react-native';

import { Icon, RoundButton, Text, TextButton, useFit, useLook } from './look';
import { Chat, SavedChat } from './useChat';

const day = 86_400_000;
function when(t: number) {
  const d = new Date(t), now = new Date();
  const start = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
  if (t >= start) return d.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
  if (t >= start - day) return 'Yesterday';
  if (t >= start - 6 * day) return d.toLocaleDateString([], { weekday: 'long' });
  return d.toLocaleDateString([], { day: 'numeric', month: 'short' });
}

/** The chats saved on this phone, newest first. */
export function ChatsScreen({ chat, onBack, onOpen }: { chat: Chat; onBack: () => void; onOpen: (id: string) => void }) {
  const l = useLook();
  const { top, bottom } = useFit();
  const remove = (c: SavedChat) => Alert.alert('Delete this chat?', c.turns[0]?.question, [
    { text: 'Cancel', style: 'cancel' },
    { text: 'Delete', style: 'destructive', onPress: () => chat.remove(c.id) },
  ]);
  const removeAll = () => Alert.alert('Delete all chats?', 'They are only on this phone, so they can’t be brought back.', [
    { text: 'Cancel', style: 'cancel' },
    { text: 'Delete all', style: 'destructive', onPress: chat.removeAll },
  ]);
  return (
    <View style={{ flex: 1 }}>
      <ScrollView showsVerticalScrollIndicator={false} contentContainerStyle={{ paddingTop: top + 64, paddingBottom: bottom + 24 }}>
        <Text accessibilityRole="header" size={30} weight={500} tight={-0.035} style={{ marginHorizontal: 24, marginBottom: 6 }}>Chats</Text>
        <Text mute size={14} style={{ marginHorizontal: 24, marginBottom: 18 }}>Saved only on this phone. Each chat remembers only itself.</Text>
        {chat.chats.length === 0 && <Text mute style={{ marginHorizontal: 24, marginTop: 24 }}>No chats yet.</Text>}
        {chat.chats.map((c, i) => {
          const lastAnswer = [...c.turns].reverse().find((t) => t.answer)?.answer.trim().replace(/\s+/g, ' ');
          return (
            <Pressable key={c.id} accessibilityRole="button" accessibilityHint="Opens the chat. Hold to delete it." onPress={() => onOpen(c.id)} onLongPress={() => remove(c)}
              style={({ pressed }) => ({ backgroundColor: pressed ? l.solid : undefined })}>
              <View style={[styles.row, { borderTopColor: l.line, borderTopWidth: i === 0 ? StyleSheet.hairlineWidth : 0, borderBottomColor: l.line }]}>
                <View style={{ flexDirection: 'row', alignItems: 'baseline', gap: 12 }}>
                  <Text size={17} weight={500} numberOfLines={1} style={{ flex: 1 }}>{c.turns[0].question}</Text>
                  <Text size={13} mute>{when(c.updated)}</Text>
                </View>
                {lastAnswer ? <Text size={15} mute numberOfLines={2} line={1.4}>{lastAnswer}</Text> : null}
                {c.id === chat.chatId && <Text size={13} mute>Open now</Text>}
              </View>
            </Pressable>
          );
        })}
        {chat.chats.length > 1 && <View style={{ marginHorizontal: 24, marginTop: 24, alignSelf: 'flex-start' }}><TextButton title="Delete all chats" onPress={removeAll} /></View>}
      </ScrollView>
      <View style={{ position: 'absolute', left: 0, right: 0, top: 0, height: top + 56, backgroundColor: l.bg }} />
      <View style={{ position: 'absolute', left: 16, top: top + 4 }}><RoundButton label="Back" onPress={onBack}><Icon name="back" /></RoundButton></View>
    </View>
  );
}

const styles = StyleSheet.create({
  row: { paddingHorizontal: 24, paddingVertical: 16, gap: 4, borderBottomWidth: StyleSheet.hairlineWidth },
});
