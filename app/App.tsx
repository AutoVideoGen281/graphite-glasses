import { useFonts } from 'expo-font';
import * as SplashScreen from 'expo-splash-screen';
import { StatusBar } from 'expo-status-bar';
import { useCallback, useEffect, useState } from 'react';
import { BackHandler } from 'react-native';
import { SafeAreaProvider } from 'react-native-safe-area-context';

import { refreshAccount } from './src/account';
import { ChatScreen } from './src/ChatScreen';
import { Graphite } from './src/graphite';
import { Home } from './src/Home';
import { LookFade, Screens } from './src/look';
import { applyLook, Settings } from './src/Settings';
import { Setup } from './src/Setup';
import { useChat } from './src/useChat';

SplashScreen.preventAutoHideAsync();
// Before the first screen is drawn, so it never shows the wrong one first.
if (Graphite.look() !== 'system') applyLook(Graphite.look());
refreshAccount();

type Screen = 'setup' | 'home' | 'chat' | 'settings';

export default function App() {
  const [loaded, failed] = useFonts({
    Geist: require('@expo-google-fonts/geist/400Regular/Geist_400Regular.ttf'),
    'Geist-Medium': require('@expo-google-fonts/geist/500Medium/Geist_500Medium.ttf'),
    'Geist-SemiBold': require('@expo-google-fonts/geist/600SemiBold/Geist_600SemiBold.ttf'),
  });
  const [screen, setScreen] = useState<Screen>(() => (Graphite.isSetUp() ? 'home' : 'setup'));
  const chat = useChat();
  const home = useCallback(() => setScreen('home'), []);
  const ready = loaded || !!failed;

  useEffect(() => { if (ready) SplashScreen.hideAsync(); }, [ready]);
  // After setup, the app finds the glasses again by itself.
  useEffect(() => { if (Graphite.isSetUp()) Graphite.startGlasses(); }, []);
  useEffect(() => {
    if (screen !== 'chat' && screen !== 'settings') return;
    const s = BackHandler.addEventListener('hardwareBackPress', () => { home(); return true; });
    return () => s.remove();
  }, [screen, home]);

  if (!ready) return null;
  return (
    <SafeAreaProvider>
      <StatusBar style="auto" />
      <Screens name={screen}>
        {screen === 'setup' && <Setup onDone={() => { Graphite.setSetUp(true); Graphite.startGlasses(); home(); }} />}
        {screen === 'home' && <Home onAsk={() => setScreen('chat')} onSettings={() => setScreen('settings')} />}
        {screen === 'chat' && <ChatScreen chat={chat} onBack={home} />}
        {screen === 'settings' && <Settings onBack={home} onSignedOut={chat.clear} onSetUp={() => { Graphite.stopGlasses(); Graphite.setSetUp(false); setScreen('setup'); }} />}
      </Screens>
      <LookFade />
    </SafeAreaProvider>
  );
}
