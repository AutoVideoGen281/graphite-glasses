import { useCallback, useEffect, useRef, useState } from 'react';

import { Graphite, Line, Problem } from './graphite';

/** A chat saved on the phone. Only its own questions and answers are sent with a new question. */
export type SavedChat = { id: string; updated: number; turns: Turn[] };
export type Turn = { id: string; question: string; answer: string; state: 'asking' | 'done' | 'problem'; problem?: Problem; message?: string };

let count = 0;
const newId = () => `${Date.now()}-${++count}`;
const KEEP = 50;

function load(): SavedChat[] {
  try {
    const all = JSON.parse(Graphite.chats()) as SavedChat[];
    // A question that was still being answered when the app closed has no answer to show.
    return all.map((c) => ({ ...c, turns: c.turns.flatMap((t): Turn[] => t.state !== 'asking' ? [t] : t.answer ? [{ ...t, state: 'done' }] : []) }))
      .filter((c) => c.turns.length > 0);
  } catch {
    return [];
  }
}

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
    return () => { s.remove(); cancelAnimationFrame(frame); };
  }, [edit]);

  const send = useCallback((question: string, replaces?: string) => {
    const before = all.current.filter((t) => t.id !== replaces);
    const turn: Turn = { id: newId(), question, answer: '', state: 'asking' };
    const lines: Line[] = before.filter((t) => t.state === 'done' && t.answer)
      .flatMap((t): Line[] => [{ role: 'user', text: t.question }, { role: 'assistant', text: t.answer }]);
    change(() => [...before, turn]);
    Graphite.ask(turn.id, [...lines, { role: 'user', text: question }]);
  }, [change]);
  const stop = useCallback(() => all.current.filter((t) => t.state === 'asking').forEach((t) => Graphite.stopAnswer(t.id)), []);
  const busy = turns.some((t) => t.state === 'asking');

  // Saved once each answer has finished.
  const saved = useRef(chats);
  const keep = useCallback((next: SavedChat[]) => { saved.current = next; setChats(next); Graphite.saveChats(JSON.stringify(next)); }, []);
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
  }, [keep, chatId, clear]);
  const removeAll = useCallback(() => { keep([]); clear(); }, [keep, clear]);

  return { turns, send, stop, clear, busy, chats, chatId, open, remove, removeAll };
}
export type Chat = ReturnType<typeof useChat>;
