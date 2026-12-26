# synth
Perl/TK synthesizer

## Optional XS renderer

Run `perl native/build.pl` with the same Perl that runs `GUI.pl`, then restart
the synth. The build uses that Perl's development headers and C toolchain and
installs the extension under `lib/native` for its specific Perl version and
architecture. Rebuild after changing Perl versions or updating the native source.

The GUI automatically uses XS for 16-bit patches built from sine voices,
tuned or untuned noise, or a mixture of those voices, including nested FM,
envelopes and delays. Patches containing a WAV voice use the Perl renderer,
as does a checkout without the extension.
Set `SYNTH_PERL_ONLY=1` to compare against the Perl renderer.

Run `prove -I. -Ilib t/native_render.t` after building to check the native
renderer against the Perl implementation. CI builds and loads the extension,
then runs the full silent test suite with XS available. This exercises the actual
native renderer rather than only the Perl fallback.

Tuned noise with zero or negative pitch produces silence. If frequency decay
reaches or crosses zero, the remaining frames stay silent without shortening the
stereo buffers or consuming further random draws. Perl and XS share this rule;
untuned noise still ignores pitch.

*To Do*

- Optional Evolve drums mode (default off): vary playback with occasional skipped hits, doubles and bounded timing offsets. Keep the base pattern unchanged, favour strong beats, preserve shared tempo/bar alignment, and cancel any extra hit timers on Stop/Panic. Include an Amount control; off plays the exact programmed pattern.
- Optional Evolve melody mode (default off), independently switchable from Evolve drums: introduce occasional rests, repeated notes, scale-aware pitch variations and bounded timing offsets during playback. Include its own Amount control; preserve the base phrase and shared bar alignment, restore exact programmed playback when off, and cancel pending variation events on Stop/Panic.
- Speed it all up
- Add a button to the menu to restart
- Start/fork another instance and stop this one?
- Try and speed up sin() using memoize - not any quicker
- Maybe make a simple time this program to test the idea
- Also move any multiplications inside sin() into a new function that I can memoize
- Try memoizing the main function that generates sign waves too - not any quicker
- Try memoizing pack too - didn’t work but making pack operate on a whole list in mix samples, worked but added a click!
- Try PDL one day but that’s super complex
- Getting rid of lots of If statements helped
- Optimise render generation to stop after the envelope has decayed to zero, while preserving intentional silent tails and sample-duration behaviour. Attack/decay editing is available in the Envelope tab.
- Make this into a proper TK control stick it on cpan one day
- Randomise button
- Mutate button
- Take what decimal point should be
- Take how many digits to show 
- Generate every permutation of chopping up a sample. 24 permutations if we don’t repeat them
- With the synth maybe use the TK program to set the sounds but the console program to capture the keys? As console can do key up nicely.

Originally sponsored by [PICA](https://pica.org.au/)

## Super Spinbox

The oscillator and modulator controls use one row of native Tk spinboxes. Each
digit has its own arrows. Click the tens arrow to change a value by 10, or the
hundredths arrow to change it by 0.01. Digits carry and borrow across the
decimal point. Up increases the value even when it is negative.
Use the sign arrows to negate. To replace the whole number, focus a digit and
start typing, paste, or press F2. Press Enter or Tab to apply the edit.
Invalid text is highlighted and never sent to the synthesizer; Escape restores
the last value. Controls retain -1000..1000 limits except Delay, which uses 0..1000.
External voice changes refresh the digits without triggering a second render.

Try the standalone, **silent** Tk demo (no Windows audio dependencies):

```sh
perl examples/super_spinbox.pl
```

Run the model and real Tk widget tests with Perl/Tk installed:

```sh
prove -Ilib t/super_spinbox.t
xvfb-run -a prove -Ilib t/super_spinbox_tk.t  # Linux/headless; use prove directly with a display
```

`lib/SuperSpinbox.pm` is reusable with a parent widget, scalar variable, decimal
places, bounds and change callback. `lib/SuperSpinbox/Value.pm` holds the testable
fixed-point stepping model. The full synthesizer still requires its original
Windows audio/MIDI/Moose dependencies; the demo does not play audio.


## Voice delay

**Delay** is a non-negative number of milliseconds (0..1000 in the GUI and
patch banks). It inserts stereo silence before a voice, rounding to the nearest
frame at the render sample rate. The existing render window is preserved: the
end is trimmed, and a delay at or beyond the window produces silence. WAV voices
with automatic duration retain the available source frame count after Skip ms.

A modulator's delay postpones its modulation, not the carrier's sound. Nested
delays are relative to each parent's onset: delaying a parent shifts its entire
modulation subtree, including oscillator phase and voice decay. The patch's
attack/decay envelope still runs over the overall patch timeline, so it may
attenuate a late voice. This is separate from playback chord arpeggio spacing;
like other rendered settings, voice delay transposes with the rendered sample.
Negative or non-finite delays are rejected, including in imported banks.

Silent regression checks: `prove -I. -Ilib t/voice_delay.t`.

## Playback chord memory

Turn on **Chord memory** and choose Major, Minor, Major 7th, Minor 7th,
Dominant 7th, Sus2, Sus4 or Octave. Each keyboard note triggers the already-rendered
sample on independent playback channels: Major 7th uses 0, 4, 7 and 11 semitones.
Changing this setting does **not** regenerate or rewrite the patch. Release the
key to stop all its voices; changing presets while held does not change release
behaviour. The on-screen piano buttons play one-shot chords.

Choose **Inversion**: Root, First or Second for triads; seventh chords also
allow Third (Octave offers Root/First). Each inversion raises the lowest tone
above the others, so arpeggios remain ascending. Changes apply to new notes only,
do not rerender the patch, and leave held notes unchanged. Switching chord type
resets an unsupported inversion to Root. Banks save this setting; older banks
load in Root position. Baked chords and raw Slice playback are unchanged.

Choose **Together** (default) for all chord tones at once, or **Arpeggio** for
one ascending pass through the chord. **Arpeggio step (ms)** sets the spacing
from 40–1000 ms (default 120 ms); note tails can overlap. All voice buffers are
prepared before asynchronous playback is submitted, so slow channel setup no
longer sits between tone starts. Arpeggio timing is sample padding adjusted for
each voice's playback rate, not GUI sleeps. Releasing a key also cancels tones
whose silent lead-in has not finished. Changing mode affects the next key;
mode and spacing save with the patch bank. Short sequencer gates can cut an
arpeggio off before its higher tones; use Together or shorter spacing there.

Enable **Baked chord** and choose a chord type to mix into the patch sample.
The selection is saved per patch and uses the same menu choices as chord memory.
Older patches using the original Fmaj7/C voicing now use Major 7th. Playing a note transposes
the whole sample from C3.
The GUI's default bass patch now starts with that option off, so playback chord
memory builds harmony from a single-note sample rather than stacking chords.
Other patches that already contain a chord will still transpose that whole chord.

Active voices get separate slots, growing as needed rather than wrapping over a
held note. Completed/released slots are reused. This is not literally unlimited
hardware polyphony: the Windows audio driver may impose its own device limits.
A partial chord failure releases the voices already started.

## Keyboard Sustain

Turn on **Sustain** beside the keyboard Pitch/Slice control to let pitched
computer-keyboard notes finish their existing sample buffers after key release.
It does not loop sounds or lengthen their rendered envelopes. Release and press
the same key again to overlap repeated notes; Together and Arpeggio chords keep
their complete voice groups.

Sustain starts off and is not saved in banks. Turning it off stops released tails
but leaves keys you are still holding alone. Leaving the synth window, switching
keyboard mode, loading a bank or using Panic clears deferred keyboard playback.
Bank loading resets the toggle to off. Sequencer melody, kick, gates, one-shot
mouse auditions and raw Slice playback keep their existing behaviour. Rendered
patches, samples and WAV exports are unchanged.

## Panic / All notes off

Click **Panic / All notes off** beside the chord controls to stop the sequencer
and silence every playback channel, including keyboard notes, one-shot piano
and explorer auditions, and arpeggio tones still in their silent lead-in.
Held-key bookkeeping is cleared so you can play again. The patch, chord settings
and sequencer pattern are unchanged; the sequencer stays stopped until Play.
If a device refuses to pause, the other channels are still attempted and an
error is shown. A failed channel is retained for another Panic attempt.

## Mini sequencer

**Randomise & Play** regenerates unlocked melody steps in the 16-step phrase
and immediately plays the selected 4/8/16-step loop.
Keep clicking until you hear something you like; **Play** repeats the current
phrase, **Stop** silences it. Tempo is 40–240 BPM with sixteenth-note steps.
**Tap tempo**, beside BPM, measures quarter-note beats using the monotonic clock.
The second tap gives an estimate; up to four recent intervals smooth out jitter.
Taps less than 125 ms after the last accepted tap are ignored without shifting
the timing anchor. A pause longer than two seconds starts a fresh estimate.
The rounded result stays within 40–240 BPM, clamping faster/slower estimates.
Tapping updates the numeric BPM without starting playback, rerolling notes or
restarting transport. During playback the pending step stays put; subsequent
intervals use the new tempo for both melody and kick. This approximately matches
speed, not external beat alignment. Tap history is session-only.

The clock uses monotonic deadlines so playback setup and UI refresh do not add
to every step's duration. Fractional intervals are preserved; after a long stall,
timing restarts from the current callback rather than bursting through missed
notes. Actual audio-device latency is not compensated.
**Swing** defaults to **Straight** (equal sixteenths). **Light** divides each
pair 60:40; **Triplet** divides it 2:1. Each pair keeps the same total duration
at the selected BPM, including rests. Swing edits take effect at the next pair,
without moving the pending step; Play restarts on the long half of the pair.
The swing choice is session-only; notes, BPM and patch banks are unchanged.

**Kick** enables a synthesised bass drum, defaulting off. Tick **K** beside any
step to program a 16-step rhythm, including offbeats and melody rests. The
**Four-on-the-floor** button resets to steps 1, 5, 9 and 13 without changing
the melody or starting playback. Live edits affect future onsets on the shared
swung sixteenth grid, without restarting transport. Melody randomisation leaves
the kick pattern intact. The pattern is session-only, not saved in patch banks.
Volume (0–100%), Punch (0–100) and Decay (80–500 ms) shape the next hit;
Decay is the envelope time constant, with the complete hit lasting three times
that value and fading to silence. Higher Punch starts the pitch sweep higher.
Randomise changes the melody but retains these drum settings. Swing and Gate
apply to the melody; the kick stays on the shared quarter-note pulse.
Turn drums off to silence the kick immediately. Stop, Panic and window close
release both tracks. These controls are session-only, not saved in patch banks
or exported patch WAVs. No external samples or software are required.

The kick renders once per settings/sample-rate change, preferably in XS, with a
matching Perl fallback. Playback reuses cached stereo PCM on its own channel,
without chord expansion, pitch transposition or changes to the melody's random
stream. Each new beat retriggers the kick rather than accumulating long kick tails.
After updating, close the synth and run `perl native/build.pl` with the Perl
used to run the GUI to enable the new native kick generator (including Windows).

**Gate (%)** sets note length from **10–100%** of each swung step. The default
**100%** retains the existing release at the next step; lower values give a
shorter, staccato phrase without moving note onsets or changing the patch
envelope. Edits apply to the next note, not the already scheduled release.
Stop, Panic and restart cancel pending releases; short gates release every
chord voice, including arpeggio tones still waiting in their silent lead-in.
Use Together or shorter arpeggio spacing if higher tones are cut off. Gate is
session-only, not saved in patch banks. Timing is best-effort: slow rendering
or a stalled event loop can delay release; elapsed short gates release as soon
as the callback can run, without creating catch-up note bursts.

Choose a major, minor or minor-pentatonic scale for the next randomisation.
The numbered buttons show notes/rests; click to mute or restore a step's original
pitch. Clicking an original rest generates a note in the selected scale. Muting
and restoring does not reroll notes, even if the scale has changed. Randomising
starts a fresh phrase and forgets the old phrase's muted pitches.
Each step also has a compact **note menu**: choose any of the 24 chromatic pitches
within the current two-octave range to fix that note without rerolling the phrase.
The scale only limits randomisation, not manual edits. Choosing a pitch enables
an original rest or muted step; the numbered button still mutes/restores it.
While stopped, picks apply immediately without auditioning. During playback,
**\*** marks edits queued for the next loop boundary; timing and the held note
are left alone. Stop keeps pending edits. Randomise preserves locked pending
edits and discards unlocked ones with the old phrase. Muting a queued note keeps the new pitch available to restore.
Note edits are session-only, not patch-bank settings or sequence save/recall.
Use **Key** (C–B, default C) to transpose the whole phrase without rerolling
notes, rests or remembered muted pitches, or regenerating the sound. While
playing, **(next loop)** marks a key change queued for step 1; selecting again
replaces that pending choice. Stop keeps the selected key. Note labels and menus
update when it takes effect. The key is session-only, like the pattern.
At octave 7 only C–G are available within the supported root range; lower the
octave for higher keys. Octave + stays disabled when it would exceed that range.
Use **Octave - / Octave +** to set the sequencer's root octave from 0–7,
independently of the computer keyboard. Changing octave updates the labels and
the next playing step without changing the pattern or restarting its clock.
This octave is session-only. Chord memory applies
to the sequencer too, using the current patch without regenerating it.

**Accents** defaults off, leaving all notes at their existing volume. Turn it
on to enable the small **A** (Accent) checkboxes beside each note menu: ordinary notes
play at 50% amplitude (about -6 dB), marked notes at the existing 100%, never
boosted. Changes affect the next onset, not a currently held note. All chord
and arpeggio voices receive the same attenuation; kick volume, gate, swing,
patch timbre and WAV exports are unchanged. Marks survive mute/restore, pitch
edits, Stop/Panic and switching Accents off/on. Randomise clears only unlocked
accent marks; locked marks remain. The switch and marks are session-only, not bank settings.

This is a small 303-inspired idea generator, not a 303 emulation: no
slide or sequence save/load in this prototype. Rendered low-pass tone shaping is available (see below).
A silent portable UI demo prints generated frequencies instead of playing audio:

```sh
perl examples/mini_sequencer.pl
```

All automated tests use real Tk widgets (under Xvfb on CI) and a fake WaveOut
backend for playback; they never access audio hardware. They cover stepping,
carry/borrow, typed/external edits, chord pitches, held-key release, device errors,
random-pattern bounds and the sequencer clock/stop/restart lifecycle. Windows
sound output and full synth GUI playback still need an on-device listening test.

```sh
xvfb-run -a prove -I. -Ilib t/*.t
```

Final 16-bit stereo PCM output saturates at -32768..32767 instead of wrapping
loud peaks into inverted audio. Normal-level samples keep their existing bytes;
raw synthesis samples and FM modulation retain their original headroom. This
applies to playback, sliced playback and WAV export. Lower voice gain if you
want to avoid hard-clipping distortion altogether.

## Musical FM explorer

The GUI now offers a musically biased alternative to the old independent-knob
**Mutate** button:

1. Choose **Bass**, **Pluck**, **Bell**, **Soft keys** or **Texture**.
2. Set **Wildness** (0–100), then click **New sound** to generate and audition.
3. Click **Like this** to make the current sound the starting point for variations.
4. Click **Variation** to explore nearby brightness/envelopes without changing
   its frequency ratios or operator structure. Repeated variations start from
   the keeper, not from one another, so they do not wander indefinitely.
5. **Undo** restores the previous sound (up to 32 changes per patch this session).

New sounds prefer family-appropriate ratios and linked amplitude/modulation
shapes. Bass/pluck/keys favour harmonic relationships; bells/textures deliberately
include inharmonic ratios. Higher Wildness permits more detuning and unusual
ratios. The renderer's PCM modulator levels are derived from frequency deviation
rather than arbitrary volume percentages. Carrier pitch stays stable and generated
levels/durations are bounded. Wildness/family affect **New sound**; **Variation**
remains gentle. The sequencer stops before changing a sound, and auditions use the
existing playback path (including chord memory when enabled).

**Like this is not a disk save.** The keeper and Undo history are session-only;
use File → Save to persist the patch bank. Audio buffers and Tk
objects are not copied into Undo history. A generation/render/playback exception
restores the previous sound and cache without consuming history. The old raw
`Patch::mutate` API remains available to existing callers.

The generator is intentionally biased, not an automatic judge of musical quality.
Headless tests render every family at low/high Wildness and check finite,
non-silent, unclipped samples and silent tails; Windows listening tests are still
needed to tune the results. Spectral headroom is a reference-note heuristic, not
an anti-aliasing filter or a guarantee for every transposition.

A silent demo renders waveforms and prints their sizes without opening audio:

```sh
perl examples/fm_patch_explorer.pl
```


## Duplicate a patch

Click **Duplicate patch...** below the patch list to make an independently
editable copy in the same bank. The name starts with a unique suggestion such
as `bass copy`, `bass copy 2`, and so on; you can change it before confirming.
Existing names are never overwritten. Cancel or close the name dialog to keep
the current patch and bank unchanged.

The copy includes envelopes, baked chord, oscillator settings, pan, WAV references
and recursively nested modulators, but not playback caches, explorer keepers or
Undo history. WAV files remain shared references, not copied audio files. Bank
limits (128 patches, 256 total voices and nesting/size limits) are checked before
a silent render. A validation, missing-sample or render failure inserts nothing.
After success, the copy is selected without auditioning, and playback is stopped
so the next keyboard note uses the new sound. The original's settings and Undo
history are retained. Use **File → Save** to persist both patches; duplication
counts as an unsaved bank change. No XS rebuild is required for this control.

## Saving and loading patch banks

- **File → Save / Save As…** saves all patches in a versioned `.synth.json` bank.
- **File → Open…** restores the bank and selected patch. Ctrl+S and Ctrl+O work too.
- Voices, nested FM modulators, envelopes and playback chord-memory settings are
  included. Rendered audio, channels, device handles and GUI objects are not.
- Loading rebuilds real Patch/Voice objects and renders the selected sound; it
  does not start playback. A failed parse or selected-sound render keeps the
  current bank. Saving writes a temporary file beside the destination before
  replacement; an unsuccessful write/replacement retains the previous file.
- WAV-based voices reference files, not embedded audio. Paths are relative to
  the bank where possible: keep those samples alongside it when moving banks.
  Missing WAVs are not recreated; a missing sample prevents rendering its patch.
- Sequencer patterns, explorer keeper/Undo history and other session state are
  not saved. There is no automatic startup load or exit save.
- Opening a bank, importing legacy JSON or closing the window offers **Save /
  Discard / Cancel** when bank settings have changed. Cancel or a failed/cancelled
  save keeps the current sounds and window. Reverting edits to their saved values
  clears the warning; navigation and audio caches do not trigger it. Legacy imports
  remain unsaved until saved as a new bank.

**Older dumps:** File → Import legacy JSON… uses the optional `JSON::Syck`
module to recover settings from the old whole-object format, ignoring cached
binary audio and runtime state. The repository's historical `patches.json` was
checked with this importer. Import forces Save As, preserving the original dump.
Valid standard-JSON old dumps can also be opened with the normal reader.

New banks use core `JSON::PP`; XML or object-serialisation libraries are not
needed. Local `*.synth.json` banks are git-ignored. Do not commit personal sample
assets or private paths to the public repository.


## Exporting a sound

**File → Export sound as WAV…** saves the selected patch's current reference-note
(C3) sound as a standard 16-bit stereo PCM WAV at the bank's sample rate.
A valid cached render is exported byte-for-byte, including the exact noise you
auditioned, rather than generating a new random waveform. Missing or stale
caches are rendered once before export. Freshness includes sound settings,
nested modulators, tone, baked chords, reference pitches, render format and WAV
source contents (even if a replaced file keeps its size and timestamp).
Use it in a DAW or sampler; transpose it there from the reference note.
This is separate from saving an editable patch bank. It does not record the
sequencer or add playback chord memory. A legacy baked chord is part of the
patch itself and remains included, just as in its rendered sound.
Export does not play audio. It writes a temporary file beside the destination
and replaces the destination only after a successful write; failures keep an
existing file and restore the previous cached sound, even if a provisional
refresh had completed. Cache fingerprints are runtime-only, not bank contents.
No non-16-bit or non-stereo format is silently relabelled.
Keep personal exported audio out of this public repository.


## Noise levels

Tuned and untuned noise are centred around zero instead of carrying a large
positive DC offset. The random range is shifted, not doubled: at 16 bits it is
-16384 through 16383 before voice gain/envelopes. This retains the previous
noise's AC energy without an automatic loudness boost. Tuned sample-and-hold
boundaries and existing gain/decay timing are unchanged.

## Choosing a WAV sample for a voice

Select **file** in a voice's waveform menu, then use **Choose sample...** to browse
for a WAV or MP3 sample. A compact filename is shown underneath. File voices nested as FM
modulators have the same chooser. Choosing file without an existing sample opens
the dialog first; cancelling restores the previous waveform selection.

Selection validates the WAV and renders the current patch silently. It does not
automatically audition the sample. The sequencer stops before a valid sound
change. Cancel does nothing; validation or rendering failure keeps the old voice
settings, sample reference, cached PCM and transpose frequency, and leaves the
GUI usable. Switching to sine/noise keeps the sample reference for switching
back. The default bundled sample now uses a portable path beside the program.

This uses the current file renderer, not a new audio conversion engine: choose
standard uncompressed **16-bit mono or stereo PCM WAV** at the synth's sample rate
(normally **44100 Hz**). Mono samples are duplicated into left and right before
gain, pan, delay and FM-modulator processing; stereo channels remain separate.
A different sample rate now offers **Convert a copy** using optional FFmpeg.
Choose a new WAV filename; the suggested name ends in `-converted.wav`.
Conversion preserves duration, pitch and mono/stereo channel layout, uses a
band-limited resampler, and leaves the source untouched. For example, a 48 kHz
stereo recording can be used in a 44.1 kHz bank. Cancel leaves the sound and
transport unchanged. Missing FFmpeg, conversion or rendering failures keep the
previous voice and cached sound; failed rendering removes only the newly
created copy. Successful conversion participates in shared Undo, but Undo does
not delete the durable WAV. Saved banks reference that copy and need no FFmpeg
to reload it. Conversion is synchronous, so long recordings may take a while.

Different bit depths, compressed/extensible formats and empty/broken files are
still rejected rather than silently interpreted. Convert those formats first.
Direct loading and bank rendering remain strict; automatic conversion occurs
only after confirmation in the sample chooser.

### FFmpeg setup and MP3 import on Windows

MP3 import and WAV rate conversion use your existing FFmpeg installation, not a CPAN decoder. The
program never downloads FFmpeg and the repository does not include its binary.
Open **File → Settings...**, browse to `ffmpeg.exe`, and click **Save**. The path
is remembered in `perl-synth-settings.json` under `%APPDATA%` (or `$HOME`), not in
patch banks or this repository. Blank uses automatic discovery. It takes effect
on the next import. Cancel/Close without saving leaves the saved path unchanged.
Alternatively set a path before launching, for example in Command Prompt or a
local launcher `.cmd` file:

```bat
set "SYNTH_FFMPEG=C:\Tools\ffmpeg\bin\ffmpeg.exe"
perl GUI.pl
```

Do not include quote characters *inside* the variable value. The environment variable overrides the saved GUI setting. If neither
is set, the importer checks for `ffmpeg.exe` beside `GUI.pl`, then on `PATH`.
The optional local executable is git-ignored. On Linux/macOS use `ffmpeg` and
set `SYNTH_FFMPEG` to its full path if needed. Without a decoder, normal WAV
loading still works and MP3 import explains how to configure it.

Choose an MP3, then choose a **new WAV filename** for the conversion. The original
MP3 is untouched; existing destination files are never overwritten. FFmpeg
converts to standard 16-bit stereo PCM at the bank's sample rate before the
existing silent render. Mono MP3s feed both channels; stereo separation is
preserved. Cancellation, decode failure or render failure keeps the old sound;
a failed render also removes its newly created conversion. Conversion runs
synchronously, so a long recording may take a while to import.

The voice and saved bank reference the **converted WAV**, not the MP3 or a
temporary file. Keep that WAV alongside the bank when moving it. FFmpeg is only
needed when importing, not when playing or reloading the converted sample.
Converting cannot recover quality already lost in MP3 compression. This path
does not add time-stretching or change playback transposition.

Banks keep their existing relative sample-reference format, without embedding
recordings. Keep external samples with the bank when moving it. Never commit
personal recordings or local user banks to this public repository.

Silent generated-fixture checks (with the usual Perl/Tk dependencies installed):

```
xvfb-run -a prove -I. -Ilib t/voice_sample.t t/voice_sample_tk.t t/full_gui_tk.t
```

These cover real selection/rendering, cancellation, invalid formats/files,
nested voices, partial render rollback, bank references and actual Tk callbacks.
They never open audio hardware. Native Windows audio still needs a listening test.


### Oscillator mute

Each root oscillator has a **Mute** checkbox. It silences that layer without
changing its volume, pan, sample, envelopes or FM modulators. Remaining layers
keep the same level and render length, even when every oscillator is muted.
Uncheck it to restore the layer. Modulators have no separate mute control.

Mute defaults off for older banks. Bank save/load, patch duplication and Undo
retain the setting; edits regenerate the playback/export cache silently.
Notes already sounding retain their old buffer; play a new note to hear the edit.
Raw Slice mode still plays the original sample, not the rendered patch.
Muted oscillators still render internally, preserving the random stream and
the sound of later noise layers; mute is an audition tool, not a CPU bypass.

Both Perl and compiled XS mixing support mute, including baked chords. Close
the synth, run `perl native/build.pl` after updating and restart it. Until rebuilt,
an older native binary safely falls back to Perl rendering.
Silent coverage: `prove -I. -Ilib t/mute.t t/full_gui_tk.t` (Tk needs a display).

### Oscillator stereo pan

Each root oscillator has a **Pan** slider from **-100 (Left)** through
**0 (Centre)** to **+100 (Right)**, in 1% steps. Drag or use arrow keys;
the position applies on release as one Undo step. **C** resets it to centre.
Centre is the default and leaves existing patches unchanged. Pan is applied
as stereo balance after FM synthesis, amplitude decay, delay and the patch
envelope, so moving a sound never changes its modulation depth or cuts off a
right-panned decaying note. Modulators do not have a Pan control.

Stereo WAVs retain their separate left and right channels: Centre preserves
both, Left silences only the right channel, and Right silences only the left.
This is balance, not a stereo-to-mono downmix. Bank files store numeric `pan`
from -1 to +1 (intermediate positions are also supported by the renderer).
Older banks without `pan` load at Centre. Pan edits support **Undo**; saved
banks, explorer variations and Undo after generating a new sound retain pan.

Rebuild the native renderer after updating: `perl native/build.pl`, then restart
the synth. Both the Perl fallback and compiled XS mixer support stereo pan,
including baked chords. Silent regression coverage: `prove -I. -Ilib t/pan.t
t/native_render.t` and the headless full-GUI test.

The waveform displays left (green, solid) and right (cyan, dashed) channels on
shared time and amplitude scales. Either channel can extend the visible tail;
opposite-phase signals are drawn separately, not summed. Pixel extrema retain
brief peaks when viewing longer sounds.

Stereo boundary handling zero-pads shorter channels when applying the patch
envelope or packing playback/export PCM, so a longer right-channel tail is not
truncated. Direct sine rendering also lets either channel finish independently.

FM remains a mono control signal: stereo WAV modulators are downmixed using
`(left + right) / 2`, then multiple modulators are averaged as before. Left-only
and right-only files therefore have equal influence; identical stereo/mono
signals retain their level. Exactly opposite-phase stereo cancels in this
explicit downmix (not in audible stereo playback or the waveform display).
Nested modulator pan is still ignored, so moving a carrier does not change
its modulation depth. Silent regression coverage: `t/stereo_boundaries.t`.

## Future improvement: true stereo FM

The current mono FM control path is usable; true stereo FM is a deferred
sound-design enhancement, not a blocker for ordinary stereo playback. Consider
an explicit stereo FM mode with independent left/right carrier phases and
channel-matched modulation throughout nested voices, without a stereo-to-mono
downmix. Feed mono modulators equally to both sides. Retain the existing mono
FM mode for bank compatibility and make the mode explicit in saved settings.
Implement matching Perl and XS behaviour, with silent tests for right-only and
opposite-phase modulation, nested voices, pan, save/load and native parity
(samples, frame counts, PCM and random-stream consumption).

## Slice keyboard mode

The keyboard’s **Pitch / Slice** toggle selects ordinary pitched patch playback
or equal-time chops of the loaded sample. Slice mode reads the **full WAV of the
first root file voice**, including a WAV converted from MP3, not just the patch’s
render-length window. It bypasses patch envelopes, voice effects, chord memory
and arpeggios, keeping stereo and the original sample rate/pitch.

Choose **1–14 slices**. Computer keys are ordered `Z S X D C V G B H N J M , .`;
the first N keys play slices 1–N. For example, 10 slices means Z plays the first
tenth and N the last tenth. The first 13 segments can also use the visible piano
buttons; segment 14 is on the period key. Slices have equal lengths within one
sample frame, cover the entire recording without gaps/overlap, and stop at their
segment boundary. Held-key repeat is ignored; key release stops only that key’s
slice. Mouse clicks audition a complete segment. Panic stops all slices.

Slice mode/count are session controls, not saved sound settings. Returning to
Pitch restores normal notes; the sequencer continues its existing pitched
behaviour. Slice boundaries are hard cuts by default, not automatic transient detection.
Enable **Smooth slice edges** for approximately 2 ms linear fades at both ends
of each segment. Both stereo channels get the same gain; frame count, pitch,
source files and the unfaded interior stay unchanged. Tiny slices shorten the
fades to fit (one/two-frame slices become silent). The toggle is session-only,
defaults off and takes effect on the next triggered slice; it does not fade an
early manual key release. XS and the Perl fallback produce identical PCM.

## Rendered patch envelope

Open the **Envelope** tab beside Tone and Echo. Set **Attack s**, **Decay s** and
**Render s**, then choose **Apply envelope** (or press Enter in a field). Values
are seconds, each from 0 to 60. Typing alone does not alter the patch. Apply
renders silently without rerolling FM ratios or other voice settings; play a
keyboard note to hear it. The existing shared Undo restores the three fields as
one change, including their previous rendered sound. These settings already save
with banks and are retained when duplicating a patch.

Attack rises from silence to the peak, followed immediately by the existing
linear decay to silence. This is rendered shaping, not key-release ADSR or a
sustain level: transposing playback also changes its speed. An inline warning
appears when attack plus decay extends beyond the render window. It does not
automatically extend the window, trim samples or change the envelope timing.

**Render s = 0** preserves automatic WAV sample duration, including Skip and
Reverse behaviour. Oscillator-only patches need a positive render length; zero
can produce an empty sound. Both Attack and Decay at zero produce silence. Echo
tails do not count as additional time for the initial envelope. Invalid values
and failed rendering restore the previous settings, audio/cache and Undo state.

## Rendered low-pass tone

**Low-pass Hz** applies a gentle, one-pole stereo low-pass after all patch voices
and baked chord tones are mixed, before PCM conversion. Enter **0** or use
**Bypass tone** for the unchanged original sound (the default for older banks).
Enter **20–20000 Hz** and click **Apply tone**, or press Return, to mellow bright
FM, noise or sample patches. At lower sample rates the effective cutoff is
limited to 49% of the sample rate, below Nyquist. Channels have independent
filter state; samples are never mixed down to mono.

Cutoff is saved in the patch bank and copied by Duplicate patch. The explorer's
**Undo** restores tone edits, including after a failed render. This is **rendered
tone shaping**, not a live filter: keyboard transposition moves the cutoff with
the cached sound. It adds no resonance, does not change FM modulation, and does
not affect the original-pitch **Slice** path. Output length is unchanged, so
filter decay beyond the end of a rendered buffer is not appended.

XS is preferred, with a matching Perl reference/fallback. Rebuild the native
module with `perl native/build.pl` after updating, using the Perl that runs the
synth (including on Windows).

## Skip into sample voices

File voices have a saved **Skip ms** entry beside **Reverse**. Type a finite,
non-negative millisecond value and press Enter or leave the field to apply it.
Zero preserves existing sounds. The position is measured from the selected
playback direction: the beginning normally, the end with Reverse. It rounds
down to complete source frames, keeping stereo channels aligned. The offset
must be strictly before the source end, but may exceed the patch render length.
The original WAV is never modified.

Skipping happens before gain/decay, voice delay, pan and patch envelopes. An
explicit render length remains unchanged, with silence after available audio;
automatic duration uses the remaining source frames. The historical forward
silent-final-frame convention remains unchanged; Reverse includes all remaining
frames. Very small skips rounding down to zero therefore preserve the old PCM.
Raw **Slice** mode still reads the complete, forward source independently.

Banks (including nested file modulators), duplication, shared Undo and cache
validation preserve Skip. Older banks default to zero. Invalid values, offsets
at/past EOF and failed previews keep the previous settings, sound, cache and Undo
history. Choosing a replacement sample that is too short for the current Skip
also fails without replacing the previous source; lower Skip first.

Silent checks: `prove -I. -Ilib t/sample_skip.t` and headless/Windows Tk tests in
`t/sample_skip_tk.t` and `t/full_gui_tk.t`. This change seeks before the existing
sample reader/reversal path; no new native symbol or XS rebuild is required.

## Reverse sample voices

File voices have a **Reverse** checkbox beside their sample chooser. It plays
source frames backwards before the patch length limit, gain/decay, delay, pan
and patch envelope are applied. A short render therefore starts at the end of
the source recording (minus Skip ms), not at the end of a trimmed forward buffer. Stereo left
and right stay paired; mono samples still feed both channels. The source WAV
(or WAV converted from MP3) is never rewritten. Raw keyboard Slice mode remains
forward and unchanged.

Reverse defaults off, including when loading older banks. It is saved per voice,
including nested file modulators, and survives duplication and variations.
Changes regenerate the cached sound silently and use the explorer's **Undo**.
A failed toggle preserves the previous direction, sound and cache. Reverse has
no effect on generated sine/noise voices. Forward playback keeps its existing
EOF-padding behaviour; reverse playback includes every available source frame
and pads any remaining render window with silence.

PCM reversal uses bounded source reads and an XS frame-copy loop when available,
with a matching Perl fallback. Close the synth and run `perl native/build.pl`
after pulling this update, using the Perl that runs the GUI (including Windows).


## Rendered stereo echo

The **Echo** tab beside **Tone** adds a finite set of fading repeats to the completed patch.
It is off by default, including in older banks. Tick **Echo**, choose **Spacing
ms** (20–1000), **Level %** (0–80) and **Repeats** (1–4), then **Apply echo**.
Default settings are 180 ms, 35% and two repeats. Each repeat's gain is the
previous repeat's gain multiplied by the level, not a feedback loop. A 50% level
with three repeats gives 50%, 25% and 12.5% taps from the original dry sound.

Echo is applied once, after final voice/baked-chord mixing and the low-pass tone
stage. Left/right channels stay separate, including stereo WAVs and opposite
phase audio. A maximum four-second tail is appended at the reference pitch;
empty audio and zero-level echo add no tail. No source recording is altered.
Repeats can overlap and clip at the normal PCM output limit: reduce oscillator
volume or echo level for more headroom. Echo does not change FM modulation.

**Apply echo** commits the controls as one shared Undo step and previews the
sound. **Bypass echo** turns it off while retaining spacing, level and repeat
settings. These settings save with patches, survive duplication and legacy
import, and participate in render/export cache validation. Failed previews
retain the previous patch and cached audio. Raw **Slice** playback and
the separate kick drum bypass patch echo. WAV export includes the rendered tail.

This is a rendered effect, not a tempo-synchronised delay: playing higher notes
shortens its spacing/tail and lower notes lengthen them. It does not follow the
sequencer BPM or provide live delay sweeps.

The sample-processing loop uses XS where available, with the same Perl fallback
for an older/missing extension. Close the synth and run `perl native/build.pl`
after updating to enable the new native echo loop. Silent impulse, stereo,
parameter-boundary, RNG, save/load, duplication, Undo, failed-render, export and
XS/Perl parity checks are in `t/echo.t`; real Tk control checks are in
`t/full_gui_tk.t`. These do not replace listening tests on Windows.


### Triangle waveform

Choose **triangle** from a voice's waveform menu for a rounded bass/lead tone.
It shares the pitch, envelope, delay, pan and FM controls, can also be a modulator,
and is preserved by banks, duplication and shared Undo. Existing banks still
open with their original waveforms. Waveform changes regenerate silently.

Triangle uses at most 16 odd partials (harmonics 1 through 31), with 1/n² levels.
Partials taper between 80% of Nyquist and Nyquist, using instantaneous frequency;
at/above Nyquist the fundamental is silent instead of folding down. This reduces
aliasing versus a naive cornered waveform. Very fast/deep FM may still introduce
sidebands; it is not an oversampled, brick-wall-limited FM oscillator.

Matching Perl and XS renderers are included. Close the synth, pull, then run
`perl native/build.pl` with the same Perl used to run the synth, and restart.
An older native library safely falls back to Perl for Triangle until rebuilt.

## Original-note tuning for sample voices

For a file voice, click **Tune...**, enable **Sample tuning**, enter the recording's
**Original note** (for example A3, C#4 or Db4), then click **Apply**. Cancel leaves
the sound alone. C3 is the initial suggested setting, not detected from the WAV;
set the actual recorded note yourself. Notes use MIDI's C-1 through G9 range,
with A4 = 440 Hz. This works best with pitched, single-note recordings.

Tuning is **off by default**, including for old banks, preserving sequential
sample playback exactly. When enabled, the voice maps the recorded root to its
requested rendering pitch, including its frequency multiplier. The existing
keyboard, sequencer and chord transposition then work from that tuned reference,
alongside synthesised voices. Stereo channels remain independent; mono is
expanded before channel gain and pan. File-voice FM and frequency-decay behaviour
is unchanged: this is a fixed playback-rate mapping, not a new FM sampler.

This uses linear interpolation, not time-stretch or a band-limited resampler.
Large upward shifts can alias. Speed and duration change together. Skip and
Reverse apply in source frames before tuning; voice delay, gain/volume decay,
pan and patch effects follow it. Render length 0 uses the resampled duration;
an explicit render window remains fixed and is padded with silence after EOF.
Enabled tuning includes the final source frame rather than retaining the old
untuned forward reader's silent-final-frame quirk. Raw **Slice** is unaffected.
The source WAV is never rewritten. Tuning requires standard 16-bit PCM mono or
stereo at the bank's sample rate; use the existing converted-copy import first
for a different rate.

Each voice's enable/root settings are saved with banks, nested modulators,
duplication, shared Undo and cache fingerprints. Failed Apply restores the prior
settings, rendered sound, cache and Undo history. Changing the source retains
these per-voice settings, so check its original note again for a new recording.

The resampling hot loop has matching XS and Perl implementations. After pulling,
close the synth and run `perl native/build.pl` using the same Perl as the synth,
then restart. Silent regressions: `t/sample_tuning.t`, `t/sample_tuning_tk.t` and
`t/full_gui_tk.t`; no audio devices are opened by these tests.

## Short sequencer loops

The mini sequencer's **Loop** selector chooses **4**, **8** or **16** sixteenth
steps. It starts at 16. Unused steps are dimmed, not erased or disabled: their
notes, rests, accent marks and kick hits return when the loop is lengthened.
You can still edit those dimmed steps ahead of time. Randomise considers all sixteen stored steps, independently of the selected
loop length, replacing only melody steps without an L lock.

While playing, a new choice shows **(next loop)** and takes effect at the next
boundary of the current loop. The old loop finishes before restarting at step
one with the new length. Multiple choices before that boundary use the latest;
reselecting the active length cancels the pending change. Melody and kick use
the same playhead. BPM, swung sixteenth pairs, gate and queued note/key edits
keep their existing timing, with note/key edits applied at that same boundary.

While stopped, changes apply immediately. Stop and Panic settle a pending
choice without starting playback, cancel transport/gate timers and preserve the
pattern. Play starts the chosen loop at step one. Loop length is session-only,
not a patch-bank setting; a new synth session starts with sixteen steps.

Silent tests: `t/mini_sequencer_loop.t`, `t/mini_sequencer_loop_tk.t` and
`t/full_gui_tk.t`, including high-DPI controls and actual Panic integration.
No renderer or native ABI changed; this feature needs no additional XS rebuild.

## Lock melody steps while randomising

Each step has a compact **L** toggle. Enable it to keep that melody step when using
**Randomise & Play**. Locks start off and apply to notes or rests, their accent
marks, and remembered muted pitches. A locked rest stays silent even on the
usual anchor beats. Locking does not prevent direct note, mute or accent edits.

Locked queued pitch/mute edits survive randomisation and apply when playback
restarts at step one. Unlocked queued edits are discarded in favour of the new
melody. Unlocked accents and remembered mute notes reset as before. Kick hits
are never randomised by this action, whether their melody steps are locked or
not. An all-locked pattern stays unchanged and can still play; no random draws
are consumed for its melody.

Locks also work on dimmed steps outside a short loop. They are session-only,
not saved in patch banks, and Stop/Panic retain them. Loop length, tempo, swing
and gate retain their existing behaviour; Randomise & Play still restarts the
transport. Silent regressions are in `t/mini_sequencer_locks.t`,
`t/mini_sequencer_locks_tk.t` and the full-GUI normal/high-DPI tests. No DSP or
native ABI changed, so this feature requires no additional XS rebuild.


## Independent drum randomisation

**Randomise drums** generates a new editable 16-step kick pattern without
changing melody notes, rests, accents, locks or queued edits. If playback is
running, it keeps the existing playhead, onset/gate timers, tempo and swing;
new hits are read from the next scheduled step. It does not start or unmute
Kick. Enable **Kick** to hear the generated pattern.

The generator keeps step one as a downbeat, favours other quarter-note beats
and adds at most one occasional offbeat per beat, favouring the eighth-note
position. This is a small rhythm generator, not AI analysis of the melody.
All sixteen steps are generated even with a 4/8-step loop; the selected loop
plays its active range. K checkboxes and Four-on-the-floor remain available.

**Randomise both & Play** generates melody and kick together, then restarts
once at their shared step one. Melody locks and locked queued edits are
respected, and drum volume, punch, decay, mute, loop choice, tempo, swing and
gate are retained. The existing **Randomise & Play** still changes only melody.
Generation failure keeps both tracks' prior pattern data. No extra playback
timers or DSP changes were introduced. Patterns remain session-only, and Stop
and Panic keep the current patterns while cancelling playback as before.

Silent model/GUI checks: `t/randomise_drums.t`, `t/randomise_drums_tk.t` and
`t/full_gui_tk.t`, including high DPI and actual Panic integration. This feature
needs no new XS rebuild.
