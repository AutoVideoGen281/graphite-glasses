import { useEffect, useState } from 'react';

import { Graphite, Speech } from './graphite';

/** The voice's level and the speech downloads, as they change. */
export function useSpeech() {
  const [speech, setSpeech] = useState<Speech>(() => Graphite.speech());
  useEffect(() => {
    setSpeech(Graphite.speech());
    const heard = Graphite.addListener('speech', setSpeech);
    return () => heard.remove();
  }, []);
  return speech;
}
