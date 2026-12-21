import { useFonts } from 'expo-font';
import * as SplashScreen from 'expo-splash-screen';
import { StatusBar } from 'expo-status-bar';
import { useCallback, useEffect, useState } from 'react';
import { Appearance, BackHandler, Platform } from 'react-native';
import { SafeAreaProvider } from 'react-native-safe-area-context';

import { refreshAccount } from './src/account';
import { ChatScreen } from './src/ChatScreen';
import { ChatsScreen } from './src/ChatsScreen';
import { Graphite } from './src/graphite';
import { Home } from './src/Home';
import { LookFade, Screens, useLook } from './src/look';
import { applyLook, iconFor, Settings } from './src/Settings';
import { Setup } from './src/Setup';
import { TelegramScreen } from './src/TelegramScreen';
import { useChat } from './src/useChat';

SplashScreen.preventAutoHideAsync();
// Before the first screen is drawn, so it never shows the wrong one first.
applyLook(Graphite.look());
refreshAccount();

type Screen = 'setup' | 'home' | 'chat' | 'chats' | 'settings' | 'telegram';

export default function App() {
  const [loaded, failed] = useFonts({
    Geist: require('@expo-google-fonts/geist/400Regular/Geist_400Regular.ttf'),
    'Geist-Medium': require('@expo-google-fonts/geist/500Medium/Geist_500Medium.ttf'),
    'Geist-SemiBold': require('@expo-google-fonts/geist/600SemiBold/Geist_600SemiBold.ttf'),
  });
  const [screen, setScreen] = useState<Screen>(() => (Graphite.isSetUp() ? 'home' : 'setup'));
  const chat = useChat();
  const look = useLook();
  const home = useCallback(() => setScreen('home'), []);
  const ready = loaded || !!failed;

  useEffect(() => { if (ready) SplashScreen.hideAsync(); }, [ready]);
  // After setup, the app finds the glasses again by itself.
  useEffect(() => { if (Graphite.isSetUp()) Graphite.startGlasses(); }, []);
  useEffect(() => {
    if (screen === 'setup' || screen === 'home') return;
    const s = BackHandler.addEventListener('hardwareBackPress', () => { setScreen(screen === 'chats' ? 'chat' : screen === 'telegram' ? 'settings' : 'home'); return true; });
    return () => s.remove();
  }, [screen, home]);

  // On Android the icon can't follow the phone by itself, so it is matched here when the look is System.
  useEffect(() => {
    if (Platform.OS !== 'android') return;
    iconFor(Graphite.look());
    const s = Appearance.addChangeListener(() => { if (Graphite.look() === 'system') iconFor('system'); });
    return () => s.remove();
  }, []);

  if (!ready) return null;
  return (
    <SafeAreaProvider>
      <StatusBar style={look.dark ? 'light' : 'dark'} />
      <Screens name={screen}>
        {screen === 'setup' && <Setup onDone={() => { Graphite.setSetUp(true); Graphite.startGlasses(); home(); }} />}
        {screen === 'home' && <Home onAsk={() => setScreen('chat')} onSettings={() => setScreen('settings')} />}
        {screen === 'chat' && <ChatScreen chat={chat} onBack={home} onChats={() => setScreen('chats')} />}
        {screen === 'chats' && <ChatsScreen chat={chat} onBack={() => setScreen('chat')} onOpen={(id) => { chat.open(id); setScreen('chat'); }} />}
        {screen === 'settings' && <Settings onBack={home} onSignedOut={chat.clear} onTelegram={() => setScreen('telegram')}
          onSetUp={() => { Graphite.stopGlasses(); Graphite.setSetUp(false); setScreen('setup'); }} />}
        {screen === 'telegram' && <TelegramScreen onBack={() => setScreen('settings')} />}
      </Screens>
      <LookFade />
    </SafeAreaProvider>
  );
}
