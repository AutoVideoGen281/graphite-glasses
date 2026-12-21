import { useEffect, useState } from 'react';

import { Graphite, Telegram } from './graphite';

/** The Telegram account as the native side sees it. It changes by itself while signing in. */
export function useTelegram() {
  const [t, setT] = useState<Telegram>(() => Graphite.telegram());
  useEffect(() => {
    const s = Graphite.addListener('telegram', setT);
    // It may have changed before the listener was added.
    setT(Graphite.telegram());
    return () => s.remove();
  }, []);
  return t;
}
