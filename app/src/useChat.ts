import { useCallback, useEffect, useRef, useState } from 'react';

import { ChatFile, DraftEvent, DraftState, Graphite, Line, Problem } from './graphite';

/** A chat saved on the phone. Only its own questions and answers are sent with a new question. */
export type SavedChat = { id: string; updated: number; turns: Turn[] };
export type Turn = {
  id: string; question: string; files?: ChatFile[]; answer: string; state: 'asking' | 'done' | 'problem'; problem?: Problem; message?: string;
  /** Telegram messages ChatGPT prepared in this turn. */
  drafts?: Draft[];
};
export type Draft = { id: string; to: string; kind: 'person' | 'group'; text: string; files: { uri: string; kind: 'photo' | 'video' }[]; state: DraftState; message?: string };

let count = 0;
const newId = () => `${Date.now()}-${++count}`;
const KEEP = 50;

/** Drafts live only while the app runs, so those from before can't be sent any more. */
const settled = (d: Draft): Draft => d.state === 'waiting' ? { ...d, state: 'canceled', message: 'Not sent' }
  : d.state === 'sending' ? { ...d, state: 'failed', message: 'The app closed while sending it. Check in Telegram whether it arrived.' } : d;

/** Points a saved file at the attachments folder as it is now: the folder moves when the app is updated. */
function rebase<F extends { uri: string }>(files: F[], base: string): F[] {
  return files.map((f) => ({ ...f, uri: base + (f.uri.split('/').pop() ?? '') }));
}

function load(): SavedChat[] {
  try {
    const base = Graphite.attachmentsFolder().replace(/\/?$/, '/');
    const all = (JSON.parse(Graphite.chats()) as SavedChat[]).map((c) => ({
      ...c,
      turns: c.turns.map((t) => ({
        ...t,
        ...(t.files ? { files: rebase(t.files, base) } : {}),
        ...(t.drafts ? { drafts: t.drafts.map((d) => ({ ...d, files: rebase(d.files, base) })) } : {}),
      })),
    }));
    // A question that was still being answered when the app closed has no answer to show.
    const chats = all.map((c) => ({ ...c, turns: c.turns.flatMap((t): Turn[] => t.state !== 'asking' ? [t] : t.answer ? [{ ...t, state: 'done' }] : [])
      .map((t) => (t.drafts ? { ...t, drafts: t.drafts.map(settled) } : t)) }))
      .filter((c) => c.turns.length > 0);
    // Photos and videos of chats that are gone.
    Graphite.forgetFiles(filesOf(chats.flatMap((c) => c.turns)));
    return chats;
  } catch {
    return [];
  }
}

const filesOf = (turns: Turn[]) => turns.flatMap((t) => [...(t.files ?? []).map((f) => f.uri), ...(t.drafts ?? []).flatMap((d) => d.files.map((f) => f.uri))]);

/** What ChatGPT is told happened to each message it prepared. */
const OUTCOME: Record<DraftState, string> = {
  waiting: 'shown, waiting for the person to tap Send', sending: 'being sent', sent: 'sent', queued: 'still on its way, Telegram keeps trying',
  failed: 'not sent', canceled: 'canceled by the person, not sent',
};
const told = (t: Turn) => t.answer + (t.drafts ?? []).map((d) => `\n[Telegram message to ${d.to}: ${OUTCOME[d.state]}${d.state === 'failed' && d.message ? ` (${d.message})` : ''}]`).join('');

/** The open chat, and the chats saved on this phone. */
export function useChat() {
  const [chats, setChats] = useState(load);
  const [chatId, setChatId] = useState(newId);
  const [turns, setTurns] = useState<Turn[]>([]);
  const all = useRef(turns);
  const change = useCallback((f: (t: Turn[]) => Turn[]) => { all.current = f(all.current); setTurns(all.current); }, []);
  const edit = useCallback((id: string, f: (t: Turn) => Partial<Turn>) => change((ts) => ts.map((t) => (t.id === id ? { ...t, ...f(t) } : t))), [change]);

  useEffect(() => {
    // Words come in faster than the screen can draw them, so they are added once per frame.
    const waiting = new Map<string, string>();
    let frame = 0;
    const flush = () => {
      cancelAnimationFrame(frame);
      frame = 0;
      for (const [id, text] of waiting) edit(id, (t) => ({ answer: t.answer + text }));
      waiting.clear();
    };
    const s = Graphite.addListener('answer', (a) => {
      if (a.text) {
        waiting.set(a.id, (waiting.get(a.id) ?? '') + a.text);
        frame ||= requestAnimationFrame(flush);
        return;
      }
      flush();
      edit(a.id, () => (a.done ? { state: 'done' } : { state: 'problem', problem: a.problem, message: a.message }));
    });
    const d = Graphite.addListener('draft', (e: DraftEvent) => {
      if (e.turn) {
        const draft: Draft = { id: e.id, to: e.to ?? '', kind: e.kind ?? 'person', text: e.text ?? '', files: e.files ?? [], state: e.state };
        edit(e.turn, (t) => ({ drafts: [...(t.drafts ?? []), draft] }));
        return;
      }
      const update = (t: Turn) => (t.drafts?.some((x) => x.id === e.id)
        ? { ...t, drafts: t.drafts.map((x) => (x.id === e.id ? { ...x, state: e.state, message: e.message } : x)) } : t);
      if (all.current.some((t) => t.drafts?.some((x) => x.id === e.id))) return change((ts) => ts.map(update));
      // A chat that isn't open any more.
      keepRef.current?.(saved.current.map((c) => ({ ...c, turns: c.turns.map(update) })));
    });
    return () => { s.remove(); d.remove(); cancelAnimationFrame(frame); };
  }, [edit, change]);

  const send = useCallback((question: string, files: ChatFile[] = [], replaces?: string) => {
    const before = all.current.filter((t) => t.id !== replaces);
    const turn: Turn = { id: newId(), question, answer: '', state: 'asking', ...(files.length ? { files } : {}) };
    const lines: Line[] = before.filter((t) => t.state === 'done' && (t.answer || t.drafts?.length))
      .flatMap((t): Line[] => [{ role: 'user', text: t.question, files: t.files ?? [] }, { role: 'assistant', text: told(t) }]);
    change(() => [...before, turn]);
    Graphite.ask(turn.id, [...lines, { role: 'user', text: question, files }]);
  }, [change]);
  const stop = useCallback(() => all.current.filter((t) => t.state === 'asking').forEach((t) => Graphite.stopAnswer(t.id)), []);
  const busy = turns.some((t) => t.state === 'asking');

  // Saved once each answer has finished.
  const saved = useRef(chats);
  const keep = useCallback((next: SavedChat[]) => { saved.current = next; setChats(next); Graphite.saveChats(JSON.stringify(next)); }, []);
  const keepRef = useRef(keep);
  keepRef.current = keep;
  const forget = useCallback((chatsLeft: SavedChat[], open: Turn[]) => Graphite.forgetFiles(filesOf([...chatsLeft.flatMap((c) => c.turns), ...open])), []);
  useEffect(() => {
    if (busy || turns.length === 0) return;
    const old = saved.current.find((c) => c.id === chatId);
    if (old && JSON.stringify(old.turns) === JSON.stringify(turns)) return;
    keep([{ id: chatId, updated: Date.now(), turns }, ...saved.current.filter((c) => c.id !== chatId)].slice(0, KEEP));
  }, [busy, turns, chatId, keep]);

  const clear = useCallback(() => { stop(); change(() => []); setChatId(newId()); }, [change, stop]);
  const open = useCallback((id: string) => {
    const c = saved.current.find((x) => x.id === id);
    if (!c) return;
    stop();
    change(() => c.turns);
    setChatId(id);
  }, [change, stop]);
  const remove = useCallback((id: string) => {
    keep(saved.current.filter((c) => c.id !== id));
    if (id === chatId) clear();
    forget(saved.current, id === chatId ? [] : all.current);
  }, [keep, chatId, clear, forget]);
  const removeAll = useCallback(() => { keep([]); clear(); forget([], []); }, [keep, clear, forget]);
  const sendDraft = useCallback((id: string) => Graphite.sendDraft(id), []);
  const cancelDraft = useCallback((id: string) => Graphite.cancelDraft(id), []);

  return { turns, send, stop, clear, busy, chats, chatId, open, remove, removeAll, sendDraft, cancelDraft };
}
export type Chat = ReturnType<typeof useChat>;
