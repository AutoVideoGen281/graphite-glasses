import { useCallback, useEffect, useRef, useState } from 'react';

import { Graphite, Line, Problem } from './graphite';

export type Turn = { id: string; question: string; answer: string; state: 'asking' | 'done' | 'problem'; problem?: Problem; message?: string };

let count = 0;
const newId = () => `${Date.now()}-${++count}`;

/** The open chat. It lives in memory only: nothing is saved, and "New chat" forgets it. */
export function useChat() {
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
  const clear = useCallback(() => { stop(); change(() => []); }, [change, stop]);

  return { turns, send, stop, clear, busy: turns.some((t) => t.state === 'asking') };
}
export type Chat = ReturnType<typeof useChat>;
