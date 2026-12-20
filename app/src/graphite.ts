import { NativeModule, requireNativeModule } from 'expo';

// The glasses and ChatGPT run in Swift and Kotlin, so they keep working while the phone is locked.
// The screens only talk to this.

export type Glasses = { state: 'off' | 'blocked' | 'looking' | 'connecting' | 'connected'; problem?: string | null };
export type Account = { signedIn: boolean; planOn: boolean; email?: string | null };
export type Problem = 'canceled' | 'declined' | 'signIn' | 'planOff' | 'notAllowed' | 'limit' | 'offline' | 'busy' | 'other';
export type Choice = 'light' | 'dark' | 'system';
export type Line = { role: 'user' | 'assistant'; text: string };
export type Answer = { id: string; text?: string; done?: boolean; problem?: Problem; message?: string };

declare class GraphiteModule extends NativeModule<{ glasses: (g: Glasses) => void; answer: (a: Answer) => void }> {
  glasses(): Glasses;
  startGlasses(): void;
  stopGlasses(): void;
  account(): Promise<Account>;
  isSetUp(): boolean;
  setSetUp(done: boolean): void;
  look(): Choice;
  setLook(look: Choice): void;
  chats(): string;
  saveChats(json: string): void;
  /** iPhone: light, dark or system. Android: light or dark. */
  setIcon(look: string): void;
  signIn(): Promise<Account>;
  cancelSignIn(): void;
  signOut(): Promise<boolean>;
  ask(id: string, chat: Line[]): void;
  stopAnswer(id: string): void;
}

export const Graphite = requireNativeModule<GraphiteModule>('Graphite');

export const USAGE = 'https://chatgpt.com/settings/usage';
