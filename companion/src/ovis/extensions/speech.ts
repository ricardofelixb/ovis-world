/** Pocket TTS's built-in English voices; the first is the default. */
export const SPEECH_VOICES = [
  "alba", "anna", "azelma", "bill_boerst", "caro_davy", "charles", "cosette", "eponine", "eve", "fantine", "george",
  "jane", "jean", "javert", "marius", "mary", "michael", "paul", "peter_yearsley", "stuart_bell", "vera",
] as const;
export type SpeechVoice = (typeof SPEECH_VOICES)[number];
export const SPEECH_DEFAULT_VOICE: SpeechVoice = "alba";

/** The longest stretch one speech synthesis request may carry. */
export const SPEECH_MAX_CHARS = 1000;
