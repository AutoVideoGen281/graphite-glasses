import { NativeModule, requireNativeModule } from 'expo';

// The glasses, ChatGPT and Telegram run in Swift and Kotlin, so they keep working while the phone is locked.
// The screens only talk to this.

export type Glasses = { state: 'off' | 'blocked' | 'looking' | 'connecting' | 'connected'; problem?: string | null };
export type Account = { signedIn: boolean; planOn: boolean; email?: string | null };
export type Problem = 'canceled' | 'declined' | 'signIn' | 'planOff' | 'notAllowed' | 'limit' | 'offline' | 'busy' | 'other';
export type Choice = 'light' | 'dark' | 'system';
/** The voice the glasses answer with. */
export type VoiceChoice = 'female' | 'male';
/** A photo or video attached in the chat, copied into the app's own folder. Duration is in seconds. */
export type ChatFile = { uri: string; kind: 'photo' | 'video'; width: number; height: number; duration: number };
export type Line = { role: 'user' | 'assistant'; text: string; files?: ChatFile[] };
export type Answer = { id: string; text?: string; done?: boolean; problem?: Problem; message?: string };

export type TelegramState = 'unavailable' | 'off' | 'starting' | 'phone' | 'code' | 'password' | 'email' | 'emailCode' | 'noAccount' | 'connected' | 'leaving';
/** `hint` is the cloud password's hint, or where a code was sent: app, sms, call, fragment or email. */
export type Telegram = { state: TelegramState; name?: string | null; phone?: string | null; hint?: string | null };
export type DraftState = 'waiting' | 'sending' | 'sent' | 'queued' | 'failed' | 'canceled';
/** A Telegram message ChatGPT prepared. Only the person's tap on Send sends it. Later events carry only id, state and message. */
export type DraftEvent = {
  id: string; state: DraftState; message?: string;
  turn?: string; to?: string; kind?: 'person' | 'group'; text?: string; files?: { uri: string; kind: 'photo' | 'video' }[];
};

declare class GraphiteModule extends NativeModule<{
  glasses: (g: Glasses) => void; answer: (a: Answer) => void; telegram: (t: Telegram) => void; draft: (d: DraftEvent) => void;
}> {
  glasses(): Glasses;
  startGlasses(): void;
  stopGlasses(): void;
  account(): Promise<Account>;
  isSetUp(): boolean;
  setSetUp(done: boolean): void;
  look(): Choice;
  setLook(look: Choice): void;
  voice(): VoiceChoice;
  setVoice(voice: VoiceChoice): void;
  /** Says a short sample in that voice on the phone's speaker. */
  previewVoice(voice: VoiceChoice): void;
  chats(): string;
  saveChats(json: string): void;
  /** iPhone: light, dark or system. Android: light or dark. */
  setIcon(look: string): void;
  signIn(): Promise<Account>;
  cancelSignIn(): void;
  signOut(): Promise<boolean>;
  ask(id: string, chat: Line[]): void;
  stopAnswer(id: string): void;

  telegram(): Telegram;
  connectTelegram(): void;
  /** Answers the step the status asks for. Resolves to a problem to show, or null. */
  telegramEnter(step: TelegramState, value: string): Promise<string | null>;
  disconnectTelegram(): Promise<void>;
  sendDraft(id: string): void;
  cancelDraft(id: string): void;
  /** Copies a picked photo or video into the app's folder. */
  keepFile(uri: string): Promise<string | null>;
  /** Deletes kept files that aren't in the list. */
  forgetFiles(keep: string[]): void;
  /** Where kept files are now. It moves when the app is updated, so saved chats find their files by name. */
  attachmentsFolder(): string;
}

export const Graphite = requireNativeModule<GraphiteModule>('Graphite');

export const USAGE = 'https://chatgpt.com/settings/usage';
