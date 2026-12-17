# howl

![the opening](screenshots/opening.png)

A Juno-106 screaming into a distortion pedal, and a drum machine: the
classic French-house groove.

- The synth holds one low note: a square wave, its sub-oscillator up and
  some noise.
- The filter sits near full resonance. Each sixteenth sends it somewhere
  else, gliding there.
- The pedal behind crushes it all. With the filter low, the sub and the
  note come through. Open it, and the resonance takes over and the
  clipping eats the bass.
- The drums are howl's own kick and hat, a TR-808 or a TR-909.

## Play

| | |
|---|---|
| E1 | tempo |
| E2 | the filter under your hand, added to the sequence |
| E3 | the bender: pitch and filter, springs back when you let go |
| K2 | play / stop |
| K3 (hold) | scream: the filter jumps up while held |
| K1 + E1 | page: play, groove, drums, juno, pedal |

On the play page, the line is the filter's path: where it passes the sound, from low on the left to high on the right, shivering when the resonance screams. The thin upright lines are the harmonics of the note, and the sub below them. Underneath, one bar for each sixteenth shows where the filter goes on that step, with the drums below it: kick and snare as squares, the clap as a dot, the hat as a dash. The bright step is the one playing, and the number at the top right is the tempo.

![playing: the filter's path over the bar, the steps below](screenshots/playing.png)

**groove:** six lanes over sixteen steps. E1 picks the lane, E2 the step.

On the groove page, the top line names the lane, the step and its value (here the filter, step 1, 0.21). The tall bars are the filter on each step, the small dashes under them the note, and the squares below the drums, one row each; a brighter square is an accent. The dotted lines are the closed and open positions of the filter, and the frame is the step you are on.

![groove: the filter lane, a bar per step, and the drums below](screenshots/groove.png)

| lane | E3 | K3 |
|---|---|---|
| filter | where the filter goes | between closed and open |
| note | the note, from the root (the drone moves only when it changes) | back to the root |
| kick | off, on, accented | accented / off |
| snare | off, on, accented | on / off |
| clap | on / off | on / off |
| hat | off, on, accented, open | the next of those |

**drums:** E1 picks the kit, E2 a knob, E3 turns it, K3 hits its drum. The
kit is also in the parameters, under *drums*.

- **fitted**, the one howl starts with: its own kick and hat, made to
  match the recording (see *The sound*): the kick's level, hit and body
  pitch, how fast it falls, decay and click; the hat's level, tone and
  decay. It plays the kick and hat lanes only.
- **808**: a TR-808's voicing board in real time (the TR808 UGen), with its
  panel's knobs.
- **909**: a TR-909's bass drum, snare and clap, each its circuit,
  rendered ahead at the knobs as they are (the TR909R UGen). The
  knobs are its panel's: BD tune, attack, decay, level; SD tune, tone,
  snappy, level; HC level; the hats' decays and level; accent; volume.

A real 909's hats are not circuits but recordings, kept in a ROM chip.
howl plays recordings of a real 909's hats from `~/dust/audio/tr909-ar/`
when they are there; they do not come with it, and without them the 909's
hats are silent (the drums page says so). The 808 and the fitted kit have
their own hats.

**juno:** the panel's sliders: res, env, kbd, the bender's depth on the
filter, pwm, sub, noise, hpf. E2 picks one, E3 moves it, K3 puts it back
where howl sets it.

The top line names the slider and its value (here the resonance, 0.92). Each slider is one of the panel's: the white one is the one E3 moves.

![juno: the sliders](screenshots/juno.png)

**pedal:** level, high, low, dist, middle and its frequency, and the drive
into the pedal. E2 picks one, E3 turns it. K3 bypasses the pedal, to hear
the synth alone.

**Grid** (optional), a column per step:
- rows 1 to 4 are the filter: row 4 closed, row 2 open, row 1 past it;
- row 5 claps, on and off;
- row 6 snares: on, accented, off;
- row 7 hats: on, accented, open, off;
- row 8 kicks: on, accented, off.

A grid of 64 shows eight steps, those of the step chosen: hold K1 and press
its left half for steps 1 to 8, its right half for 9 to 16. On a grid of
256 the filter has eight rows (8 closed, 4 open, above it past it), and each
way to strike a drum has its row: 9 claps; 10 and 11 snares, accented and
plain; 12 to 14 hats, open, accented and closed; 15 and 16 kicks, accented
and plain.

**MIDI:**
- keys play the synth over the sequence;
- the mod wheel is the hand on the filter;
- pitch bend is the bender.

The groove is saved when the script stops. *groove: back to default* in
the parameters brings back the measured one.

## The sound

The synth is the [Ultramaster KR-106](https://github.com/kayrockscreenprinting/ultramaster_kr106)'s
Juno-106 engine, as a SuperCollider UGen (KR106). The pedal is MT2, a
model of the MT-2 circuit. The drum machines are the TR-808's and the
TR-909's voicing boards, part by part, from
[Lemus](https://github.com/lemus-dev/lemus)'s circuits (TR808, TR909R).
The fitted kick is a sine whose pitch falls, with a click; the fitted hat
is high-passed noise.

The patch:

- **DCO:** pulse at 50 %, sub 0.86, noise 0.65, a little PWM, HPF at 0
  (its bass boost).
- **VCF:** resonance 0.92, envelope 0.25, keyboard tracking full.
- **VCA:** gate. No chorus.
- **Pedal:** dist 0.9, high 0.56, low 0.6, middle full at 0.49, drive 1.4.

These values were found by measurement against a recording of this sound,
in two steps.

1. **The timbre**, from a passage where the synth plays alone. Its frames
   fall into two states, filter closed and filter open. The patch, the
   pedal and the two filter positions were searched until both states'
   sixth-octave spectra matched: 4.5 dB rms from 40 Hz to 10 kHz.
2. **The groove**, from a passage with the drums. That passage gives the
   third-octave spectrum of each sixteenth, averaged over the bars. The
   filter position and hat level of each step, the glide and the fitted
   kick were searched until it matched: 3.5 dB rms over all steps and
   bands, down from 5.4 dB for howl's first version.

The script itself was measured the same way, as it plays in norns-js:
3.5 dB.

## Install

howl needs three UGens that SuperCollider does not have: KR106, TR808 and
TR909R.

- **norns-js**: from 0.1.17, they are in its server. The script store's
  *made for norns-js* shelf has howl.
- **norns**: the three compiled for it, as plugins. Their sources are in
  [norns-js's `gear/`](https://github.com/pinktentacle/norns-js/tree/main/gear).

The script brings its SuperCollider classes in `lib/`: KR106, MT2, TR808
and TR909R. Do not install another copy of them alongside: two copies of a
class stop SuperCollider from starting.

## Licence

GPL-3.0, as the KR-106 engine it plays (`LICENSE`). `lib/TR808.sc` and
`lib/TR909R.sc` are AGPL-3.0, as Lemus's circuits (`LICENSE.AGPL`);
`lib/MT2.sc` is MIT.
