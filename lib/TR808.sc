// TR808: the Roland TR-808's voicing board as one UGen: every voice is its
// circuit, run from the service notes' schematic by Lemus's circuit solver,
// fitted to a real unit (Michael Fischer's).
//
//   TR808.ar(trig, bits, ...knobs..., jacks: false)
//
// trig    a rising edge fires a step; at audio rate, at its sample
// bits    which voices that step plays, and its accent: the sum of
//         TR808.bit[\bd], [\sd], ... [\ch] and [\accent]
// knobs   the panel's, as dial marks 0..1 (its 0..10 / 10): accent,
//         bdLevel bdTone bdDecay, sdLevel sdTone sdSnappy, ltLevel ltTuning,
//         mtLevel mtTuning, htLevel htTuning, rsLevel, cpLevel, cbLevel,
//         cyLevel cyTone cyDecay, ohLevel ohDecay, chLevel, volume (MASTER)
// lc mc hc cl ma   the switches: the toms as congas, the rim shot as claves,
//         the clap as maracas (0/1)
// unit    1: the fitted unit (default); 0: the service notes' parts
// jacks   true: 12 outputs, the master then the MULTI OUT jacks
//         bd sd lt mt ht rs cp cb cy oh ch; false: the master alone
//
// The outputs are volts / 10. AGPL-3.0, like Lemus's solver and netlists.

TR808 : MultiOutUGen {
	classvar <bit, <voices;

	*initClass {
		voices = #[\bd, \sd, \lt, \mt, \ht, \rs, \cp, \cb, \cy, \oh, \ch];
		bit = IdentityDictionary.new;
		voices.do { |v, i| bit[v] = 1 << i };
		bit[\accent] = 2048;
	}

	*ar { |trig = 0, bits = 0, accent = 0.5,
		bdLevel = 0.8, bdTone = 0.5, bdDecay = 0.5,
		sdLevel = 0.8, sdTone = 0.5, sdSnappy = 0.5,
		ltLevel = 0.8, ltTuning = 0.5, mtLevel = 0.8, mtTuning = 0.5, htLevel = 0.8, htTuning = 0.5,
		rsLevel = 0.8, cpLevel = 0.8, cbLevel = 0.8,
		cyLevel = 0.8, cyTone = 0.5, cyDecay = 0.5, ohLevel = 0.8, ohDecay = 0.5, chLevel = 0.8,
		volume = 0.7, lc = 0, mc = 0, hc = 0, cl = 0, ma = 0, unit = 1, jacks = false|
		^this.multiNew('audio', if(jacks, 12, 1), trig, bits, accent,
			bdLevel, bdTone, bdDecay, sdLevel, sdTone, sdSnappy,
			ltLevel, ltTuning, mtLevel, mtTuning, htLevel, htTuning,
			rsLevel, cpLevel, cbLevel, cyLevel, cyTone, cyDecay, ohLevel, ohDecay, chLevel,
			volume, lc, mc, hc, cl, ma, unit)
	}

	// the bits for some voices, accented or not: TR808.bits([\bd, \ch], true)
	*bits { |names, accent = false|
		^names.asArray.inject(if(accent, 2048, 0)) { |sum, v| sum + bit[v] }
	}

	init { |numOutputs ... theInputs|
		inputs = theInputs;
		^this.initOutputs(numOutputs, rate)
	}
}
