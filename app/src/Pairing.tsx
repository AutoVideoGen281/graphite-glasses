import { useEvent } from 'expo';
import { useVideoPlayer, VideoView } from 'expo-video';
import { useEffect, useRef, useState } from 'react';
import { AccessibilityInfo, AppState, Linking, PermissionsAndroid, Platform, View } from 'react-native';

import { Glasses, Graphite } from './graphite';
import { Busy, Button, FadeIn, Ping, Text, Title, useFit, useLook } from './look';
import { Picture, PICTURE_TOP, Place, Words } from './setup-parts';

// The film: the glasses start to turn, then 12 turns that look the same (so it can wait as long as it needs), then they stop.
const LOOP = 1.1;
const FIRST = 1.1;
const LAST = FIRST + 12 * LOOP;
const LIGHT = LAST + 1.95;
const END = LAST + 3;
/** How long we look before we say there is nothing. */
const PATIENCE = 20_000;

async function allowed() {
  if (Platform.OS !== 'android') return true;
  const P = PermissionsAndroid.PERMISSIONS;
  const got = await PermissionsAndroid.requestMultiple([P.BLUETOOTH_SCAN, P.BLUETOOTH_CONNECT]);
  return got[P.BLUETOOTH_SCAN] === 'granted' && got[P.BLUETOOTH_CONNECT] === 'granted';
}

export function useGlasses(): Glasses {
  return useEvent(Graphite, 'glasses', Graphite.glasses());
}

export function Pairing({ onPaired, onNothing }: { onPaired: () => void; onNothing: () => void }) {
  const l = useLook();
  const { s, height } = useFit();
  const { state, problem } = useGlasses();
  const [found, setFound] = useState(false);
  const [refused, setRefused] = useState(false);
  const [filmReady, setFilmReady] = useState(false);
  const still = useRef(false);
  const stopping = useRef(false);
  const connected = useRef(false);
  connected.current = state === 'connected';

  const player = useVideoPlayer(l.spin, (p) => {
    p.muted = true;
    p.audioMixingMode = 'mixWithOthers';
    p.timeUpdateEventInterval = 0;
  });

  useEffect(() => {
    let gone = false;
    (async () => {
      still.current = await AccessibilityInfo.isReduceMotionEnabled();
      if (gone) return;
      if (!still.current) player.play();
      if (!(await allowed())) return gone || setRefused(true);
      if (!gone) Graphite.startGlasses();
    })();
    return () => { gone = true; };
  }, [player]);

  // Keeps the glasses turning until they are connected, then lets them stop.
  useEffect(() => {
    const t = setInterval(() => {
      const at = player.currentTime;
      // Android pauses the film while it asks for permission, and both phones do when the person leaves the app.
      if (!still.current && !stopping.current && !player.playing && AppState.currentState === 'active') player.play();
      if (still.current) {
        if (connected.current) { player.currentTime = END - 0.1; setFound(true); }
      } else if (stopping.current) {
        if (at >= LIGHT || !player.playing) setFound(true);
      } else if (connected.current && at >= FIRST + LOOP) {
        // The same moment of the turn, but in the last one.
        stopping.current = true;
        player.currentTime = LAST - LOOP + ((at - FIRST) % LOOP);
      } else if (at > LAST - 0.35) player.currentTime = at - 10 * LOOP;
    }, 60);
    return () => clearInterval(t);
  }, [player]);

  useEffect(() => {
    if (state !== 'looking') return;
    const t = setTimeout(() => { Graphite.stopGlasses(); onNothing(); }, PATIENCE);
    return () => clearTimeout(t);
  }, [state, onNothing]);

  const blocked = refused || state === 'blocked';
  const off = state === 'off' && !!problem;
  const x = 340.5 * s;
  const y = PICTURE_TOP * height + 159 * s;
  return (
    <View style={{ flex: 1 }}>
      {!filmReady && <Picture source={l.start} />}
      <Picture>
        <VideoView player={player} nativeControls={false} contentFit="contain" onFirstFrameRender={() => setFilmReady(true)} style={{ flex: 1 }}
          accessibilityLabel="The glasses spin fast, then stop with their light on" />
      </Picture>
      {found ? (
        <FadeIn style={{ position: 'absolute', left: 0, right: 0, top: 0, bottom: 0 }}>
          <View style={{ position: 'absolute', left: x - 0.5, top: y - 76, width: 1, height: 62, backgroundColor: l.ink, opacity: 0.55 }} />
          <View style={{ position: 'absolute', right: 390 * s - x - 32 * s, top: y - 104 }}><Text size={14} weight={500} line={1.35}>Connected</Text></View>
          <Ping x={x} y={y} />
          <Words><Title>Your glasses are paired</Title><Text mute>58% battery, about 12 hours left</Text></Words>
          <Place><Button title="Next" onPress={onPaired} /></Place>
        </FadeIn>
      ) : blocked ? (
        <>
          <Words><Title>Allow Bluetooth</Title><Text mute>Graphite needs it to find your glasses. Turn it on for Graphite in Settings.</Text></Words>
          <Place><Button title="Open Settings" onPress={() => Linking.openSettings()} /></Place>
        </>
      ) : (
        <>
          <Words>
            <Title>{off ? 'Turn on Bluetooth' : 'Open your glasses\nand keep them close.'}</Title>
            {off && <Text mute>Graphite uses it to find your glasses.</Text>}
          </Words>
          <Place><Busy title={off ? 'Waiting for Bluetooth' : 'Looking for your glasses'} /></Place>
        </>
      )}
    </View>
  );
}
