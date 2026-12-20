import { useCallback, useEffect, useRef, useState } from 'react';

import { Account, Graphite, Problem } from './graphite';

// Every screen shows the same ChatGPT account. It is kept here, so a screen never opens with a blank.
let known: Account | undefined;
const listeners = new Set<(a: Account) => void>();

export async function refreshAccount() {
  const a = await Graphite.account();
  known = a;
  listeners.forEach((f) => f(a));
  return a;
}

export function useAccount() {
  const [account, setAccount] = useState(known);
  useEffect(() => {
    listeners.add(setAccount);
    refreshAccount();
    return () => { listeners.delete(setAccount); };
  }, []);
  return account;
}

/** Signs in and says where to go next. `why` is a sentence for the person, when there is one. */
export async function signIn(): Promise<{ ok: boolean; planOff?: boolean; why?: string }> {
  try {
    const a = await Graphite.signIn();
    return { ok: a.planOn, planOff: !a.planOn };
  } catch (e) {
    const { code, message } = e as { code?: Problem; message?: string };
    if (code === 'canceled') return { ok: false };
    if (code === 'declined') return { ok: false, why: 'ChatGPT’s page ended without a yes. Graphite needs a Plus or Pro account.' };
    if (code === 'offline') return { ok: false, why: 'There’s no internet. Check your connection and continue again.' };
    if (code === 'busy') return { ok: false, why: 'ChatGPT isn’t answering right now. Try again in a minute.' };
    return { ok: false, why: plain(message) ?? 'That didn’t work. Try again.' };
  } finally {
    await refreshAccount().catch(() => {});
  }
}
/** Expo puts its own words in front of the message. */
const plain = (m?: string) => m?.split('→ Caused by: ').pop()?.trim() || undefined;

/** Connecting from inside the app. Leaving the screen ends it. */
export function useConnect(onConnected?: () => void) {
  const [waiting, setWaiting] = useState(false);
  const [why, setWhy] = useState<string>();
  const attempt = useRef(0);
  const open = useRef(false);
  const after = useRef(onConnected);
  after.current = onConnected;

  const connect = useCallback(async () => {
    const mine = ++attempt.current;
    open.current = true;
    setWhy(undefined);
    setWaiting(true);
    const r = await signIn();
    if (mine !== attempt.current) return;
    open.current = false;
    setWaiting(false);
    setWhy(r.why);
    if (r.ok) after.current?.();
  }, []);
  const cancel = useCallback(() => {
    attempt.current++;
    if (open.current) Graphite.cancelSignIn();
    open.current = false;
    setWaiting(false);
  }, []);
  useEffect(() => () => { attempt.current++; if (open.current) Graphite.cancelSignIn(); }, []);
  return { waiting, why, connect, cancel };
}
