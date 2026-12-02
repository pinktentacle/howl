// TR909R: the TR-909's analog voices rendered ahead. The full voicing board
// (as TR909) runs in the background, a slice each control block, and renders
// each voice's hit at the knobs as they are and at the accent codes the steps
// ask for; a step plays those renders. A knob move renders its voice again;
// the last render plays until the new one is ready. For where the full board
// can't keep up in real time.
//
//   TR909R.ar(trig, bits, accents, totalAccent, ...knobs..., render: 64)
//
// trig, bits, accents, totalAccent   as TR909: bits TR909.bits([\bd, \sd]),
//         plus TR909.bit[\total]; bd sd lt mt ht rs hc only
// knobs   as TR909 (the hats' and cymbals' are taken and ignored)
// render  host samples of the board rendered a control block: 64 is as fast
//         as real time; more renders sooner and costs more
// Outputs: L, R, and how many renders are still to make (a number on an
// audio-rate channel; 0: all ready).
//
// AGPL-3.0, like Lemus's solver and netlists.

TR909R : MultiOutUGen {
	*ar { |trig = 0, bits = 0, accents = 0, totalAccent = 0,
		bdTune = 0.5, bdLevel = 0.75, bdAttack = 0.5, bdDecay = 0.5,
		sdTune = 0.5, sdLevel = 0.75, sdTone = 0.5, sdSnappy = 0.5,
		ltTune = 0.5, ltLevel = 0.75, ltDecay = 0.5, mtTune = 0.5, mtLevel = 0.75, mtDecay = 0.5,
		htTune = 0.5, htLevel = 0.75, htDecay = 0.5, rsLevel = 0.75, hcLevel = 0.75,
		hhLevel = 0.75, chDecay = 0.5, ohDecay = 0.5, crLevel = 0.75, crTune = 0.5,
		rdLevel = 0.75, rdTune = 0.5, volume = 0.7, unit = 1, render = 64|
		^this.multiNew('audio', trig, bits, accents, totalAccent,
			bdTune, bdLevel, bdAttack, bdDecay, sdTune, sdLevel, sdTone, sdSnappy,
			ltTune, ltLevel, ltDecay, mtTune, mtLevel, mtDecay, htTune, htLevel, htDecay,
			rsLevel, hcLevel, hhLevel, chDecay, ohDecay, crLevel, crTune, rdLevel, rdTune,
			volume, unit, render)
	}

	init { |... theInputs|
		inputs = theInputs;
		^this.initOutputs(3, rate)
	}
}
