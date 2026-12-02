// KR106: the Ultramaster KR-106 synthesizer engine as one UGen (stereo).
// See Juno106.sc for a player with named parameters, keys and presets.
//
//   KR106.ar(params, keys)
//
// params  the 56 parameters in the engine's order (Juno106.paramNames)
// keys    16 key slots, each [gate, MIDI note, velocity 1..127]: a gate
//         going up plays its note, going down releases it
//
// GPL-3.0 (the engine is Ultramaster KR-106's).

KR106 : MultiOutUGen {
	*ar { |params, keys|
		if(params.size != 56) { Error("KR106: 56 parameters expected, got %".format(params.size)).throw };
		if(keys.size != 16) { Error("KR106: 16 key slots expected, got %".format(keys.size)).throw };
		^this.multiNewList(['audio'] ++ params ++ keys.flatten(1))
	}
	init { |... theInputs|
		inputs = theInputs;
		^this.initOutputs(2, rate)
	}
}
