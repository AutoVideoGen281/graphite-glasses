import { ReactNode } from 'react';
import { Image, ImageSourcePropType, View } from 'react-native';

import { BAR, useFit } from './look';

/** Where the glasses sit on every setup screen, as a part of the screen's height. They never jump. */
export const PICTURE_TOP = 158 / 844;

export function Picture({ source, label, children }: { source?: ImageSourcePropType; label?: string; children?: ReactNode }) {
  const { width, height } = useFit();
  const box = { position: 'absolute' as const, left: 0, top: PICTURE_TOP * height, width, height: (width * 360) / 390 };
  if (!source) return <View style={box}>{children}</View>;
  return <Image source={source} fadeDuration={0} style={box} resizeMode="contain" accessible accessibilityRole="image" accessibilityLabel={label} />;
}

/** The words just above the button. */
export function Words({ children }: { children: ReactNode }) {
  const { bottom } = useFit();
  return <View style={{ position: 'absolute', left: 24, right: 24, bottom: bottom + BAR + 28, gap: 8 }}>{children}</View>;
}

/** The button's place. It stays the same from the first screen to the chat. */
export function Place({ children }: { children: ReactNode }) {
  const { bottom } = useFit();
  return <View style={{ position: 'absolute', left: 20, right: 20, bottom }}>{children}</View>;
}

export function Corner({ children }: { children: ReactNode }) {
  const { top } = useFit();
  return <View style={{ position: 'absolute', right: 24, top: top + 4 }}>{children}</View>;
}
