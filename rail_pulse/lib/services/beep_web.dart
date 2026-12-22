import 'package:web/web.dart' as web;

web.AudioContext? _audio;

/// Two short tones, made in the browser so no sound file is needed.
void playBeep() {
  try {
    final audio = _audio ??= web.AudioContext();
    audio.resume();
    for (final offset in const [0.0, .35]) {
      final at = audio.currentTime + offset;
      final tone = audio.createOscillator()..frequency.value = 880;
      final volume = audio.createGain()..gain.value = .4;
      tone.connect(volume);
      volume.connect(audio.destination);
      tone.start(at);
      tone.stop(at + .2);
    }
  } catch (_) {
    // Sound is blocked or missing: the on-screen alarm still shows.
  }
}
