// Engine_Howl - a Juno-106 screaming into a distortion pedal, and drums.
//
// The synth is the Ultramaster KR-106 engine (the KR106 UGen, GPL-3.0),
// the pedal the MT2 model (MT2.sc): KR106 -> drive -> MT2 -> out. One
// synth, mono (the chorus is off), the same on both sides. The drums come
// after it, one kit at a time:
//   0  the fitted ones: a synth per hit (kick, hat below)
//   1  a TR-808: the TR808 UGen, its voicing board's circuit in real time
//   2  a TR-909: the TR909R UGen, its analog voices rendered ahead by the
//      circuit; its closed and open hats AudioRealism's takes of a real 909
//      at DECAY 0-100 %, read from ~/dust/audio/tr909-ar/ when they are there
//      (they are not this script's to give: without them the hats are silent)
// TR808 and TR909R are sc-gear's (AGPL-3.0, Lemus's circuits).
//
//   kit(i)               0, 1, 2 as above
//   drums(bits, accents) a step: kick 1, snare 2, clap 4, closed hat 8,
//                        open hat 16, TOTAL ACCENT 32; accents: those
//                        accented, the same bits
//   m808(name, v)        a TR808 knob (TR808.ar's names), 0..1
//   m909(name, v)        a TR909R knob, totalAccent too, 0..1
//   drums_level(x)       the machines' level
//   polls pending909 (renders still to make), takes909 (hat takes found)
//
//   note_on(note, vel)   a key down (MIDI note, velocity 1..127)
//   note_off(note)       that key up
//   all_off()
//   juno(name, value)    a KR-106 parameter by name (see Juno106.paramNames
//                        in sc-gear): vcfRes, bender, ... (not vcfFreq: below)
//   pedal(name, value)   dist, high, low, middle, freq, level (0..1),
//                        drive (volts per unit of synth output), bypass (0/1)
//   amp(x)               output level, the drums' too
//   cut(target, glide)   the filter's position (0..1) for this step, reached
//                        in a straight line over glide seconds
//   offset(x)            added to it (the player's hand)
//   scream(x)            added on top, quickly (0 lets go)
//   kick(level)          a kick: a sine whose pitch falls from f0 to f1
//   hat(level)           a hat: high-passed noise
//   kick_set(name, v)    f0, f1 (Hz), tp, ta (s), click
//   hat_set(name, v)     freq (Hz), decay (s)
//
// The SynthDef is large (the pedal's oversampling): it goes to the server
// as a file and /d_load, which norns-js relays and norns reads as usual.

Engine_Howl : CroneEngine {
	classvar <names, <defaults;
	var synth, slotNote, next = 0, master = 1;
	var kickArgs, hatArgs;
	var kit, machine, knob808, knob909, drumsLevel, pending909, takesCH, takesOH, ohGroup;

	*initClass {
		names = #[
			\benderDco, \benderVcf, \arpRate, \lfoRate, \lfoDelay,
			\dcoLfo, \dcoPwm, \dcoSub, \dcoNoise, \hpf,
			\vcfFreq, \vcfRes, \vcfEnv, \vcfLfo, \vcfKbd,
			\vcaLevel, \attack, \decay, \sustain, \release,
			\transpose, \hold, \arpeggio, \pulse, \saw, \subOsc,
			\chorusOff, \chorusI, \chorusII,
			\octave, \arpMode, \arpRange, \lfoMode, \pwmMode,
			\vcfEnvInvert, \vcaMode,
			\bender, \tuning, \power,
			\portaMode, \portaRate,
			\transposeOffset, \benderLfo,
			\adsrMode,
			\masterVol,
			\voices, \oversample, \ignoreVelocity,
			\arpLimitKbd, \arpSync, \lfoSync,
			\monoRetrigger, \midiSysEx,
			\arpQuantize, \lfoQuantize, \oscMode
		];
		// the KR-106 plugin's defaults with the howl patch on top (the Lua
		// side sets them again from its parameters)
		defaults = #[
			0.3, 0.6, 0.234375, 0.24, 0,
			0, 0, 1, 0.5, 0,
			0.507, 0.994, 0.4, 0, 1,
			0.5, 0, 0, 1, 0,
			0, 0, 0, 1, 0, 1,
			1, 0, 0,
			1, 0, 0, 0, 1,
			0, 1,
			0, 0, 1,
			1, 0,
			0, 0,
			1,
			0.5,
			6, 2, 1,
			1, 0, 0,
			1, 0,
			6, 5, 1
		];
	}

	*new { arg context, doneCallback;
		^super.new(context, doneCallback);
	}

	alloc {
		var s = context.server;
		var def = SynthDef(\howl, {
			var params = names.collect { |n, i| NamedControl.kr(n, defaults[i]) };
			var keys = 16.collect { |i|
				[NamedControl.kr(("g" ++ i).asSymbol, 0), NamedControl.kr(("n" ++ i).asSymbol, 44), NamedControl.kr(("v" ++ i).asSymbol, 100)]
			};
			// the filter: this step's target in a straight line, the hand, the scream
			var cut = VarLag.kr(\cutTarget.kr(0.5), \cutGlide.kr(0.035), 0, \lin)
				+ Lag.kr(\cutOffset.kr(0), 0.05) + Lag.kr(\scream.kr(0), 0.03);
			var juno, drive, wet, dry, sig, held, open, gate;
			params[10] = cut.clip(0, 1);
			juno = KR106.ar(params, keys)[0];
			drive = \drive.kr(1).lag(0.05);
			wet = MT2.ar(juno * drive, \dist.kr(0.4), \high.kr(0.53), \low.kr(0.9),
				\middle.kr(0.5), \freq.kr(0.75), \level.kr(0.6));
			dry = juno * 0.35;
			sig = Select.ar(\bypass.kr(0), [wet, dry]) * \synth.kr(1).lag(0.05) * \amp.kr(1).lag(0.05);
			// a noise gate after the pedal, as after a real MT-2: the KR-106 has the
			// Juno's analog floor (hiss, 120 Hz hum) even with no key down, and the
			// pedal's gain lifts it to a wind (-34 dBFS, stopped). Open while a key
			// is down, or while the Juno still sounds over -40 dBFS (an env release;
			// its floor is ~-49); closed, the synth is silent.
			held = keys.collect { |k| k[0] }.sum > 0;
			open = (held + (A2K.kr(Lag.ar(juno.squared, 0.05).sqrt) > \gateThresh.kr(0.01))) > 0;
			gate = EnvGen.kr(Env.asr(0.002, 1, \gateRelease.kr(0.08)), open);
			sig = sig * gate;
			Out.ar(\out.kr(0), sig ! 2);
		});
		kickArgs = (f0: 280, f1: 50, tp: 0.03, ta: 0.18, click: 0.2);
		hatArgs = (freq: 7000, decay: 0.04);
		// a kick: f(t) = f1 + (f0 - f1) e^(-t/tp), amplitude e^(-t/ta), a click
		SynthDef(\howl_kick, { |out = 0, level = 0.6, f0 = 280, f1 = 50, tp = 0.03, ta = 0.18, click = 0.2|
			var fall = EnvGen.ar(Env([1, 1e-4], [tp * 9.21], \exp));
			var body = SinOsc.ar(f1 + ((f0 - f1) * fall)) * EnvGen.ar(Env([1, 1e-4], [ta * 9.21], \exp), doneAction: 2);
			var tick = WhiteNoise.ar * EnvGen.ar(Env([1, 1e-4], [0.002 * 9.21], \exp)) * click;
			Out.ar(out, ((body + tick) * level) ! 2);
		}).add;
		// a hat: noise, high-passed, decaying
		SynthDef(\howl_hat, { |out = 0, level = 0.1, freq = 7000, decay = 0.04|
			var env = EnvGen.ar(Env([1, 1e-4], [decay * 9.21], \exp), doneAction: 2);
			Out.ar(out, (HPF.ar(WhiteNoise.ar, freq) * env * level) ! 2);
		}).add;
		slotNote = Array.newClear(16);
		this.loadDef(s, def);
		synth = Synth(\howl, [\out, context.out_b], context.xg);

		// keys go round the 16 slots, so a release and the next press never
		// share one within a control block; all 16 held, the oldest is taken
		this.addCommand("note_on", "if", { arg msg;
			var note = msg[1].asInteger, vel = msg[2];
			var slot = (0..15).collect { |i| (next + i) % 16 }.detect { |i| slotNote[i].isNil } ? next;
			next = (slot + 1) % 16;
			slotNote[slot] = note;
			synth.set(("n" ++ slot).asSymbol, note, ("v" ++ slot).asSymbol, vel, ("g" ++ slot).asSymbol, 1);
		});
		this.addCommand("note_off", "i", { arg msg;
			var slot = slotNote.indexOf(msg[1].asInteger);
			if(slot.notNil) { slotNote[slot] = nil; synth.set(("g" ++ slot).asSymbol, 0) };
		});
		this.addCommand("all_off", "", {
			16.do { |slot| slotNote[slot] = nil; synth.set(("g" ++ slot).asSymbol, 0) };
		});
		this.addCommand("juno", "sf", { arg msg; synth.set(msg[1].asSymbol, msg[2]) });
		this.addCommand("pedal", "sf", { arg msg; synth.set(msg[1].asSymbol, msg[2]) });
		this.addCommand("amp", "f", { arg msg;
			master = msg[1];
			synth.set(\amp, msg[1]);
			if(machine.notNil) { machine.set(\amp, msg[1]) };
		});
		this.addCommand("synth_level", "f", { arg msg; synth.set(\synth, msg[1]) });
		this.addCommand("cut", "ff", { arg msg; synth.set(\cutGlide, msg[2], \cutTarget, msg[1]) });
		this.addCommand("offset", "f", { arg msg; synth.set(\cutOffset, msg[1]) });
		this.addCommand("scream", "f", { arg msg; synth.set(\scream, msg[1]) });
		this.addCommand("kick", "f", { arg msg;
			Synth(\howl_kick, [\out, context.out_b, \level, msg[1] * master] ++ kickArgs.asKeyValuePairs, context.xg, \addToTail);
		});
		this.addCommand("hat", "f", { arg msg;
			Synth(\howl_hat, [\out, context.out_b, \level, msg[1] * master] ++ hatArgs.asKeyValuePairs, context.xg, \addToTail);
		});
		this.addCommand("kick_set", "sf", { arg msg; kickArgs[msg[1].asSymbol] = msg[2] });
		this.addCommand("hat_set", "sf", { arg msg; hatArgs[msg[1].asSymbol] = msg[2] });

		this.allocMachines(s);
	}

	// ------------------------------------------------------------------------
	// the drum machines: a TR-808 (TR808, the circuit in real time), a TR-909
	// (TR909R, its analog voices rendered ahead by the circuit; its hats
	// AudioRealism's takes of a real 909, when they are in ~/dust/audio)
	allocMachines { |s|
		var knobs808 = #[\accent, \bdLevel, \bdTone, \bdDecay, \sdLevel, \sdTone, \sdSnappy, \ltLevel, \ltTuning,
			\mtLevel, \mtTuning, \htLevel, \htTuning, \rsLevel, \cpLevel, \cbLevel, \cyLevel, \cyTone, \cyDecay,
			\ohLevel, \ohDecay, \chLevel, \volume];
		var knobs909 = #[\bdTune, \bdLevel, \bdAttack, \bdDecay, \sdTune, \sdLevel, \sdTone, \sdSnappy,
			\ltTune, \ltLevel, \ltDecay, \mtTune, \mtLevel, \mtDecay, \htTune, \htLevel, \htDecay, \rsLevel,
			\hcLevel, \hhLevel, \chDecay, \ohDecay, \crLevel, \crTune, \rdLevel, \rdTune, \volume];
		var dir = "/home/we/dust/audio/tr909-ar/";
		var def808, def909;
		knob808 = IdentityDictionary.new;
		knob909 = IdentityDictionary.new;
		kit = 0;
		drumsLevel = 1;
		pending909 = 0;
		def808 = SynthDef(\howl_808, { |out = 0, t_trig = 0, bits = 0, gain = 15|
			var k = knobs808.collect { |n| NamedControl.kr(n, if(n == \volume, 0.7, if(n.asString.endsWith("Level"), 0.8, 0.5))) };
			var sig = TR808.ar(t_trig, bits, *k);
			Out.ar(out, (sig * gain * \amp.kr(1).lag(0.05)) ! 2);
		});
		def909 = SynthDef(\howl_909, { |out = 0, t_trig = 0, bits = 0, accents = 0, gain = 2.52|
			var k = knobs909.collect { |n| NamedControl.kr(n, if(n == \volume, 0.7, if(n.asString.endsWith("Level"), 0.75, 0.5))) };
			var sig = TR909R.ar(t_trig, bits, accents, \totalAccent.kr(0), *(k ++ [1, \render.kr(128)]));
			SendReply.kr(Impulse.kr(5), '/howl/pending909', A2K.kr(sig[2]));
			Out.ar(out, sig[0..1] * gain * \amp.kr(1).lag(0.05));
		});
		this.loadDef(s, def808);
		this.loadDef(s, def909);
		// a take, played once; a gate lets a closed hat cut an open one
		SynthDef(\howl_take, { |out = 0, buf = 0, amp = 1, gate = 1|
			var env = EnvGen.kr(Env.asr(0, 1, 0.002), gate, doneAction: 2);
			var sig = PlayBuf.ar(1, buf, BufRateScale.kr(buf), doneAction: 2);
			Out.ar(out, (sig * env * amp) ! 2);
		}).add;
		s.sync;
		// AudioRealism's closed and open hats at DECAY 0, 25, 50, 75, 100 %: a closed hat at code 40
		// (an accented step), an open one at 32 (Lemus's docs/firmware.md)
		takesCH = #["000", "025", "050", "075", "100"].collect { |d|
			var p = dir ++ "ClosedHat909-decay" ++ d ++ ".wav";
			if(File.exists(p)) { Buffer.read(s, p) } { nil }
		};
		takesOH = #["000", "025", "050", "075", "100"].collect { |d|
			var p = dir ++ "OpendHat909-decay" ++ d ++ ".wav";
			if(File.exists(p)) { Buffer.read(s, p) } { nil }
		};
		ohGroup = Group.tail(context.xg);
		OSCdef(\howlPending909, { |msg| pending909 = msg[3] }, '/howl/pending909');
		this.addPoll("pending909", { pending909 });
		this.addPoll("takes909", { (takesCH ++ takesOH).count(_.notNil) });

		// kit: 0 the fitted drums (kick and hat commands), 1 the 808, 2 the 909
		this.addCommand("kit", "i", { arg msg;
			var k = msg[1].asInteger;
			if(k != kit) {
				if(machine.notNil) { machine.free; machine = nil };
				kit = k;
				case
				{ kit == 1 } { machine = Synth(\howl_808, [\out, context.out_b, \amp, master] ++ knob808.asKeyValuePairs, context.xg, \addToTail) }
				{ kit == 2 } { pending909 = 7; machine = Synth(\howl_909, [\out, context.out_b, \amp, master] ++ knob909.asKeyValuePairs, context.xg, \addToTail) };
				this.applyDrumsLevel;
			};
		});
		// a step: bits kick 1, snare 2, clap 4, closed hat 8, open hat 16, TOTAL ACCENT 32;
		// accents the voices accented, the same bits
		this.addCommand("drums", "ii", { arg msg; this.step(msg[1].asInteger, msg[2].asInteger) });
		this.addCommand("m808", "sf", { arg msg;
			knob808[msg[1].asSymbol] = msg[2];
			if(kit == 1 and: { machine.notNil }) { machine.set(msg[1].asSymbol, msg[2]) };
		});
		this.addCommand("m909", "sf", { arg msg;
			knob909[msg[1].asSymbol] = msg[2];
			if(kit == 2 and: { machine.notNil }) { machine.set(msg[1].asSymbol, msg[2]) };
		});
		this.addCommand("drums_level", "f", { arg msg; drumsLevel = msg[1]; this.applyDrumsLevel });
	}

	// a large SynthDef to the server as a file, and wait for the server's
	// /done for it (up to 30 s): a sync alone can time out while it loads
	loadDef { |s, def|
		var cond = Condition.new, done;
		var path = SynthDef.synthDefDir ++ def.name ++ ".scsyndef";
		def.writeDefFile;
		done = OSCFunc({ cond.test = true; cond.signal }, '/done', s.addr, argTemplate: ['/d_load']).oneShot;
		s.sendMsg("/d_load", path);
		fork { 30.wait; if(cond.test.not) { ("Engine_Howl: no /done for " ++ def.name).warn; cond.test = true; cond.signal } };
		cond.wait;
		done.free;
	}

	applyDrumsLevel {
		if(machine.notNil) { machine.set(\gain, (if(kit == 1, 15, 2.52)) * drumsLevel, \amp, master) };
	}

	step { |bits, accents|
		var total = (bits & 32) != 0;
		var ta = ((knob909[\totalAccent] ? 0) * 31).round.asInteger;
		var hh = (knob909[\hhLevel] ? 0.5) / 0.5 * 1.1 * drumsLevel * master;
		var pick = { |set, decay| set[((decay ? 0.5) * 4).round.asInteger.clip(0, 4)] };
		case
		{ kit == 1 } {
			var b = 0;
			if((bits & 1) != 0) { b = b + 1 };
			if((bits & 2) != 0) { b = b + 2 };
			if((bits & 4) != 0) { b = b + 64 };
			if((bits & 8) != 0) { b = b + 1024 };
			if((bits & 16) != 0) { b = b + 512 };
			if(accents != 0 or: total) { b = b + 2048 };
			if(machine.notNil and: { b != 0 }) { machine.set(\bits, b, \t_trig, 1) };
		}
		{ kit == 2 } {
			var b = 0, a = 0, take;
			if((bits & 1) != 0) { b = b + 1; if((accents & 1) != 0) { a = a + 1 } };
			if((bits & 2) != 0) { b = b + 2; if((accents & 2) != 0) { a = a + 2 } };
			if((bits & 4) != 0) { b = b + 64 };
			if(total) { b = b + 2048 };
			if(machine.notNil and: { b != 0 }) { machine.set(\bits, b, \accents, a, \t_trig, 1) };
			// the hats: a closed one cuts an open one; accented at code 40 (the take), plain at
			// 25 (-7.1 dB, Lemus), TOTAL ACCENT 0.47 dB a code above
			if((bits & 8) != 0) {
				ohGroup.set(\gate, 0);
				take = pick.(takesCH, knob909[\chDecay]);
				if(take.notNil) {
					var g = if((accents & 8) != 0) { if(total) { (0.47 * (ta / 2).floor).dbamp } { 1 } } { -7.1.dbamp };
					Synth(\howl_take, [\out, context.out_b, \buf, take, \amp, hh * g], context.xg, \addToTail);
				};
			};
			if((bits & 16) != 0) {
				take = pick.(takesOH, knob909[\ohDecay]);
				if(take.notNil) {
					var g = if(total) { (0.47 * (ta / 2).floor).dbamp } { 1 };
					Synth(\howl_take, [\out, context.out_b, \buf, take, \amp, hh * g], ohGroup);
				};
			};
		};
	}

	free {
		OSCdef(\howlPending909).free;
		if(machine.notNil) { machine.free };
		(takesCH ++ takesOH).do { |b| if(b.notNil) { b.free } };
		synth.free;
	}
}
