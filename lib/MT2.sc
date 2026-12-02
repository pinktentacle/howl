// MT2 - a model of the MT-2 distortion pedal's circuit, as a pseudo-UGen.
//
//   MT2.ar(in, dist, high, low, middle, freq, level)
//
// in      the guitar, 1.0 = 1 volt at the pedal's input (a pickup gives
//         roughly 0.1 to 1 V peak)
// knobs   0..1, clockwise = more, as on the pedal: dist (gain), high, low
//         (cut/boost, centre flat), middle (cut/boost), freq (where the
//         middle acts, about 240 Hz to 5 kHz), level (output volume)
// out     volts at the pedal's output
//
// Plain SuperCollider, no plugin to compile. Every stage comes from the
// circuit (component values of the service schematic), solved exactly in
// tools/circuit.mjs; the three stages that follow a knob are computed at
// control rate in closed form, the others at init. The op-amps clip at
// their rails, the clipping diodes follow the diode equation, and the
// main clipper runs four times oversampled with antiderivative
// antialiasing (measured in scsynth: aliasing at least 58 dB below the
// signal, at full gain on high notes). See README.md.

MT2 {
	const <vsat = 3.2, <os = 4, <tableSize = 512, <eps = 1e-3;
	classvar <fTable, <bigFTable, <fsat, <hUp, <hDown, <fixed;

	*initClass {
		var curves = this.diodeCurves, h = vsat / tableSize;
		fTable = (tableSize + 3).collect { |i| curves[0].((i - 1) * h) };
		bigFTable = (tableSize + 3).collect { |i| curves[1].((i - 1) * h) };
		fsat = curves[0].(vsat);
		hUp = this.kaiser(48, 0.5 / os) * os;
		hDown = this.kaiser(64, 0.5 / os);
		fixed = this.fixedSections;
	}

	*ar { |in, dist = 0.5, high = 0.5, low = 0.5, middle = 0.5, freq = 0.5, level = 0.5|
		var sig, k = [dist, high, low, middle, freq, level].collect { |v| Lag.kr(v.clip(0, 1), 0.02) };
		var rDist = 250e3 * this.taperA(k[0]);
		var xHigh = k[1].clip(1e-4, 0.9999), xLow = k[2].clip(1e-4, 0.9999);
		var xMid = k[3].clip(1e-4, 0.9999), rFreq = 50e3 * (1 - this.taperC(k[4]));
		sig = this.cascade(in, fixed[\preA]);
		sig = this.droopFix(this.adaaHard(sig));        // op-amp 3b at its rails
		sig = this.cascade(sig, fixed[\preB]);
		sig = this.cascade(sig, this.gainSecs(rDist));  // op-amp 3a, DIST
		sig = this.cascade(sig, fixed[\toDiode]);
		sig = this.diodeBlock(sig);                     // 3a's rails, then the diodes, 4x
		sig = this.cascade(sig, fixed[\postA]);
		sig = sig.clip2(vsat).neg;                      // 4b at its rails, 4a inverts
		sig = this.cascade(sig, this.highLowSecs(xHigh, xLow)).clip2(vsat);
		sig = this.cascade(sig, this.midSecs(xMid, rFreq)).clip2(vsat);
		^sig * this.taperA(k[5]);
	}

	// --- pots: A = log (15 % of the track at half turn), C = reverse log
	*taperA { |t| var b = ((1 / 0.15) - 1).squared; ^((b ** t) - 1) / (b - 1) }
	*taperC { |t| ^1 - this.taperA(1 - t) }

	// --- filters ---------------------------------------------------------
	// A section is [b, a, w]: (b2 s^2 + b1 s + b0) / (a2 s^2 + a1 s + a0).
	// Made digital as a matched section (after Vicanek, "Matched second order
	// digital filters", 2016): the poles exact (z = e^{sT}); a numerator whose
	// zeros all lie below sr/4 exact too, its gain set where the section is
	// largest of DC, its own frequency and Nyquist; otherwise a minimum-phase
	// numerator matching the analog magnitude at DC, at the section's own
	// frequency and at Nyquist (first order: at DC and between zero and pole).
	// Same as matched() in tools/model.mjs.
	*section { |sig, sec|
		var c = this.coefficients(sec, SampleRate.ir);
		^if(c.size == 3) { FOS.ar(sig, c[0], c[1], c[2].neg) } { SOS.ar(sig, c[0], c[1], c[2], c[3].neg, c[4].neg) }
	}
	// [b0, b1, a1] (first order) or [b0, b1, b2, a1, a2]: y = b0 x + b1 x1 + b2 x2 - a1 y1 - a2 y2.
	// Numbers when sr and the section are numbers (for tests), UGens otherwise.
	*coefficients { |sec, sr|
		var b = sec[0], a = sec[1], t = 1 / sr, wn = pi * sr;
		var wmOf = { |w| w.max(2pi * sr / 48).min(0.7pi * sr) };
		var ha2 = { |w|
			var w2 = w.squared, nr = b[0] - (b[2] * w2), ni = b[1] * w, dr = a[0] - (a[2] * w2), di = a[1] * w;
			(nr.squared + ni.squared) / (dr.squared + di.squared)
		};
		var sign = if(b[0].isNumber and: { b[0] == 0 }) {
			if(a[2] == 0) { (b[1] / a[1]).sign } { if(b[2] == 0) { b[1].sign } { (b[2] / a[2]).sign } }
		} { (b[0] / a[0]).sign };
		var pa, zp, za, w1, q1, a0q, a1q, s0, s1, den, num, dd2, nd2;
		var wm, p1, p0, p2, a2q, sq0, sq1, ww, bb0, mag, zero, zmax, w0, h0, hw, hn, at, g;
		if((a[2] == 0) and: { b[2] == 0 }) {
			pa = a[0].neg / a[1];
			zp = (pa * t).exp;
			dd2 = { |w| (1 - zp).squared + (4 * zp * (w * t / 2).sin.squared) };
			za = if(b[1].isNumber and: { b[1] == 0 }) { 0 } { (b[0] / b[1]).abs };
			w1 = wmOf.(if(za.isNumber and: { za == 0 }) { pa.abs } { this.pick(za > 0, pa.abs, (za * pa.abs).sqrt) });
			q1 = (w1 * t / 2).sin.squared;
			a0q = ha2.(0) * dd2.(0);
			a1q = (((ha2.(w1) * dd2.(w1)) - (a0q * (1 - q1))) / q1).max(0);
			s0 = a0q.sqrt; s1 = a1q.sqrt;
			^[sign * 0.5 * (s0 + s1), sign * 0.5 * (s0 - s1), zp.neg]
		};
		den = this.quadratic(a[1].neg / (2 * a[2]), (a[1] / (2 * a[2])).squared - (a[0] / a[2]), t);
		dd2 = den[2];
		wm = wmOf.((a[0] / a[2]).abs.sqrt);
		p1 = (wm * t / 2).sin.squared; p0 = 1 - p1; p2 = 4 * p0 * p1;
		a0q = ha2.(0) * dd2.(0);
		a1q = ha2.(wn) * dd2.(wn);
		a2q = ((ha2.(wm) * dd2.(wm)) - (a0q * p0) - (a1q * p1)) / p2;
		sq0 = a0q.sqrt; sq1 = a1q.sqrt; ww = 0.5 * (sq0 + sq1);
		bb0 = 0.5 * (ww + (ww.squared + a2q).max(0).sqrt);
		mag = [sign * bb0, sign * 0.5 * (sq0 - sq1), sign * a2q.neg / (4 * bb0)];
		if(b[2].isNumber and: { b[2] == 0 }) { ^mag ++ den[0..1] };
		num = this.quadratic(b[1].neg / (2 * b[2]), (b[1] / (2 * b[2])).squared - (b[0] / b[2]), t);
		nd2 = num[2];
		zmax = num[3];
		w0 = (a[0] / a[2]).abs.sqrt.min(0.7pi * sr);
		h0 = ha2.(0); hw = ha2.(w0); hn = ha2.(wn);
		at = this.pick(hn > h0.max(hw), this.pick(h0 > hw, w0, 0), wn);
		g = sign * ((ha2.(at) * dd2.(at)) / nd2.(at)).sqrt;
		zero = [g, g * num[0], g * num[1]];
		^3.collect { |i| this.pick(zmax < (0.5pi * sr), mag[i], zero[i]) } ++ den[0..1]
	}
	// The digital quadratic 1 + c1 z^-1 + c2 z^-2 whose roots are e^{sT} for the
	// analog roots s = sg +- sqrt(d): [c1, c2, |P(e^{jwT})|^2 as a function,
	// the largest analog root magnitude]. The magnitude is taken from the
	// roots, (1 - r)^2 + 4 r sin^2(...) per root, which single precision
	// survives; the expanded cosine form does not near DC.
	*quadratic { |sg, d, t|
		var sqp = d.max(0).sqrt, sqn = d.neg.max(0).sqrt;
		var r = (sg * t).exp, th = sqn * t, z1 = ((sg + sqp) * t).exp, z2 = ((sg - sqp) * t).exp;
		var c1 = this.pick(d < 0, (z1 + z2).neg, -2 * r * th.cos), c2 = r.squared;
		var one = { |z, s2| (1 - z).squared + (4 * z * s2) };
		var m2 = { |w|
			var wt = w * t;
			this.pick(d < 0,
				one.(z1, (wt / 2).sin.squared) * one.(z2, (wt / 2).sin.squared),
				one.(r, ((wt - th) / 2).sin.squared) * one.(r, ((wt + th) / 2).sin.squared))
		};
		^[c1, c2, m2, this.pick(d < 0, sg.abs + sqp, (sg.squared - d).abs.sqrt)]
	}
	// Select at control rate, or at build time when the condition is already known
	*pick { |cond, ifFalse, ifTrue|
		^if(cond.isKindOf(Boolean)) { if(cond) { ifTrue } { ifFalse } } { Select.kr(cond, [ifFalse, ifTrue]) }
	}
	*cascade { |sig, secs| secs.do { |sec| sig = this.section(sig, sec) }; ^sig }

	// gain stage (op-amp 3a): 1 + Zf/Zg, Zf = (1k + DIST) || 47p, Zg = 1k + 10u
	*gainSecs { |rDist|
		var rf = 1e3 + rDist, t1 = rf * 47e-12, t2 = 1e3 * 10e-6;
		^[[[1, t1 + t2 + (rf * 10e-6), t1 * t2], [1, t1 + t2, t1 * t2], 1 / sqrt(t1 * t2)]]
	}

	// High (VR03b) and Low (VR03a) across op-amp 1a's inputs: a cubic over a cubic
	*highLowSecs { |xH, xL|
		var r = 22e3, rp = 100e3, rH = xH * (1 - xH) * rp, rL = xL * (1 - xL) * rp;
		var c4 = 10e-9, c8 = 0.22e-6, t1 = 47e-9 * 100e3, t2 = 47e-9 * 2.2e3;
		var ph = [1, (2.2e3 + rH) * c4], yh = [0, c4];
		var pl = [1, t2 + (c8 * (2.2e3 + rL)), c8 * ((2.2e3 * t1) + (rL * t2))], yl = [0, c8, c8 * t2];
		var base = this.pmul(ph, pl);
		var num = this.padd(base, this.pmul(yh, pl) * (r * xH), this.pmul(yl, ph) * (r * xL));
		var den = this.padd(base, this.pmul(yh, pl) * (r * (1 - xH)), this.pmul(yl, ph) * (r * (1 - xL)));
		// the first-order section carries the High branch: find its roots
		var zg = -1 / (((2.2e3 + rH) * c4) + (r * xH * c4)), pg = -1 / (((2.2e3 + rH) * c4) + (r * (1 - xH) * c4));
		^this.cubicOverCubic(num, den, zg, pg)
	}

	// sweepable Mid (op-amp 2a, Wien network buffered by 2b), its sign included
	*midSecs { |xMid, rFreq|
		var rs = 2.2e3 + rFreq, rp = 1 / ((1 / (2.2e3 + rFreq)) + (1 / 1e6)), cs = 22e-9, cp = 8.2e-9;
		var nw = [0, rp * cs], dw = [1, (rs * cs) + (rp * cp) + (rp * cs), rs * rp * cs * cp];
		var k = (330 + (xMid * 100e3)) / (330 + 100e3 + 330), tc = 47e3 * 100e-12;
		var num = this.padd(dw * -1, this.pmul([2, tc], nw) * (1 - k));
		var den = this.padd(this.pmul([1, tc], dw), this.pmul([2, tc], nw) * k.neg);
		var w = 2pi * 1000, d = den.collect { |v, i| v * (w ** i) };
		var pr = this.realRootNear(d, -1 / tc / w), dq = this.deflate(d, pr);
		^[
			[[1, 0, 0], [pr.neg, 1 / w, 0], pr.abs * w],
			[num, [dq[0], dq[1] / w, dq[2] / w.squared], w * (dq[0] / dq[2]).abs.sqrt]
		]
	}

	*cubicOverCubic { |num, den, numGuess, denGuess|
		var w = 2pi * 1000;
		var n = num.collect { |v, i| v * (w ** i) }, d = den.collect { |v, i| v * (w ** i) };
		var zr = this.realRootNear(n, numGuess / w), pr = this.realRootNear(d, denGuess / w);
		var nq = this.deflate(n, zr), dq = this.deflate(d, pr);
		^[
			[[zr.neg, 1 / w, 0], [pr.neg, 1 / w, 0], pr.abs * w],
			[[nq[0], nq[1] / w, nq[2] / w.squared], [dq[0], dq[1] / w, dq[2] / w.squared], w * (dq[0] / dq[2]).abs.sqrt]
		]
	}

	// the real root of d3 u^3 + d2 u^2 + d1 u + d0 nearest (in log frequency)
	// to a guess: Cardano when there is only one, the nearest of the three of
	// the trigonometric form otherwise; two Newton steps to finish
	*realRootNear { |d, guess|
		var aa = d[2] / d[3], bb = d[1] / d[3], cc = d[0] / d[3];
		var p = bb - (aa.squared / 3), q = ((2 * aa.cubed) / 27) - ((aa * bb) / 3) + cc;
		var disc = (q.squared / 4) + (p.cubed / 27);
		var sq = disc.max(0).sqrt, cbrt = { |x| x.sign * x.abs.pow(1 / 3) };
		var one = cbrt.((q.neg / 2) + sq) + cbrt.((q.neg / 2) - sq) - (aa / 3);
		var pn = p.min(-1e-20), m = 2 * (pn.neg / 3).sqrt;
		var th = ((((3 * q) / (2 * pn)) * (-3 / pn).sqrt).clip(-1, 1).acos) / 3;
		var us = 3.collect { |k| (m * (th - (2pi * k / 3)).cos) - (aa / 3) };
		var lg = guess.abs.log, dist = us.collect { |x| (x.abs.max(1e-30).log - lg).abs };
		var best = this.pick(dist[1] < dist[0], us[0], us[1]), u;
		best = this.pick(dist[2] < dist[0].min(dist[1]), best, us[2]);
		u = this.pick(disc > 0, best, one);
		2.do { u = u - (((((((d[3] * u) + d[2]) * u) + d[1]) * u) + d[0]) / ((((3 * d[3] * u) + (2 * d[2])) * u) + d[1])) };
		^u
	}
	*deflate { |d, r| var q2 = d[3], q1 = d[2] + (r * q2), q0 = d[1] + (r * q1); ^[q0, q1, q2] }
	*pmul { |a, b|
		var r = Array.fill(a.size + b.size - 1, 0);
		a.do { |x, i| b.do { |y, j| r[i + j] = r[i + j] + (x * y) } };
		^r
	}
	*padd { |...ps| var n = ps.collect(_.size).maxItem; ^n.collect { |i| ps.collect { |p| p[i] ? 0 }.sum } }

	// --- clippers ---------------------------------------------------------
	// a hard clip at the rails, first-order antiderivative antialiasing
	*adaaHard { |x|
		var x0 = Delay1.ar(x), dx = x - x0, mid = (x + x0) * 0.5, small = dx.abs < eps;
		var bigF = { |v| var av = v.abs; (av.min(vsat).squared * 0.5) + (vsat * (av - vsat).max(0)) };
		var inside = (x0.abs < vsat) * (x.abs < vsat);
		var side = ((x0 >= vsat) * (x >= vsat)) - ((x0 <= vsat.neg) * (x <= vsat.neg));
		var cross = Select.ar(small, [(bigF.(x) - bigF.(x0)) / (dx + small), mid.clip2(vsat)]);
		^Select.ar(inside, [Select.ar(side.abs, [cross, side * vsat]), mid])
	}

	// ADAA's own response in its linear region, (1 + z^-1)/2, droops 2 dB at
	// 10 kHz and 5 dB at 15 kHz at 48 kHz: a 5-tap correction
	// c0 + 2 c1 cos w + 2 c2 cos 2w, exactly its inverse at DC, sr/4.8 and
	// sr/3 (10 and 16 kHz at 48 kHz), within 0.37 dB of it up to sr/3
	*droopFix { |x|
		var c0 = 1.666666667, c1 = -0.437191348, c2 = 0.1038580147;
		var d1 = Delay1.ar(x), d2 = Delay1.ar(d1), d3 = Delay1.ar(d2), d4 = Delay1.ar(d3);
		^(x * c2) + (d1 * c1) + (d2 * c0) + (d3 * c1) + (d4 * c2)
	}

	// op-amp 3a's rails then the diodes, as one curve, run four times faster:
	// polyphase interpolation, the curve and its antiderivative from tables
	// (antiderivative antialiasing at the high rate), polyphase decimation
	*diodeBlock { |x|
		var nu = hUp.size div: os, nd = hDown.size div: os, inv = tableSize / vsat;
		var fBuf = LocalBuf.newFrom(fTable), bigFBuf = LocalBuf.newFrom(bigFTable);
		var xs = [x], vs, bigFs, fs, us, out;
		var lookF = { |v| var av = v.abs; BufRd.ar(1, bigFBuf, (av.min(vsat) * inv) + 1, 0, 4) + (fsat * (av - vsat).max(0)) };
		var lookf = { |v| BufRd.ar(1, fBuf, (v.abs.min(vsat) * inv) + 1, 0, 4) * v.sign };
		var step = { |x0, x1, bigF0, bigF1, f0, f1|
			var dx = x1 - x0, small = dx.abs < eps;
			var side = ((x0 >= vsat) * (x1 >= vsat)) - ((x0 <= vsat.neg) * (x1 <= vsat.neg));
			var y = Select.ar(small, [(bigF1 - bigF0) / (dx + small), (f0 + f1) * 0.5]);
			Select.ar(side.abs, [y, side * fsat])
		};
		(nu - 1).do { xs = xs.add(Delay1.ar(xs.last)) };
		vs = os.collect { |p| nu.collect { |j| xs[j] * hUp[(os * j) + p] }.sum };
		bigFs = vs.collect(lookF);
		fs = vs.collect(lookf);
		us = os.collect { |p|
			if(p == 0) {
				step.(Delay1.ar(vs[os - 1]), vs[0], Delay1.ar(bigFs[os - 1]), bigFs[0], Delay1.ar(fs[os - 1]), fs[0])
			} {
				step.(vs[p - 1], vs[p], bigFs[p - 1], bigFs[p], fs[p - 1], fs[p])
			}
		};
		out = os.collect { |q|
			var u = us[os - 1 - q], taps = [u];
			(nd - 1).do { taps = taps.add(Delay1.ar(taps.last)) };
			nd.collect { |j| taps[j] * hDown[(os * j) + q] }.sum
		}.sum;
		^out
	}

	// the rails and the diodes as one curve f(x) = g(k min(|x|, vsat)) sign(x),
	// g the diode node fed through r (an antiparallel pair, 1SS133 ~ 1N4148),
	// and its antiderivative F (closed form through the Wright omega function)
	*diodeCurves {
		var k = 0.8681767715, r = 1909.988897;
		var a = 1.752 * 0.02585, ris = r * 2.52e-9, c = log(ris / a), w0 = ris / a;
		var g0 = ((ris * ris) / 2) - (a * a * (w0 + ((w0 * w0) / 2)));
		var g = { |y| var yy = y + ris; yy - (a * this.omega(c + (yy / a))) };
		var gi = { |y| var yy = y + ris, w = this.omega(c + (yy / a)); ((yy * yy) / 2) - (a * a * (w + ((w * w) / 2))) - g0 };
		var f = { |x| g.(k * min(x.abs, vsat)) * x.sign };
		var bigF = { |x|
			var ax = x.abs;
			if(ax <= vsat) { gi.(k * ax) / k } { (gi.(k * vsat) / k) + (g.(k * vsat) * (ax - vsat)) }
		};
		^[f, bigF]
	}
	*omega { |z|
		var w = if(z > 1) { z - log(z) } { log(1 + exp(z)) };
		3.do { w = w - (((w + log(w) - z) * w) / (w + 1)) };
		^w
	}

	*kaiser { |n, fc, beta = 8|
		var i0 = { |x| var s = 1, t = 1; (1..29).do { |k| t = t * (x / 2 / k).squared; s = s + t }; s };
		var m = (n - 1) / 2, h;
		h = n.collect { |k|
			var t = k - m, sinc = if(t == 0) { 2 * fc } { sin(2pi * fc * t) / (pi * t) };
			sinc * i0.(beta * sqrt(1 - (t / m).squared)) / i0.(beta)
		};
		^h / h.sum
	}

	// --- the fixed stages, generated by tools/design.mjs (do not edit) ---
	*fixedSections {
		^(
			//# fixed-begin
			preA: [
				[[0, 1.508419800954e-3, 0], [1.000000000000e0, 1.500000000000e-3, 0], 6.666666666667e2],
				[[1.543590478829e-2, 9.302537024331e-5, 3.625145671953e-10], [1.000000000000e0, 9.109615537978e-5, 2.833002676474e-8], 5.941231946051e3],
				[[6.442240640583e1, 1.709673724226e-3, 0], [1.000000000000e0, 2.200000000000e-5, 0], 4.545454545455e4]
			],
			preB: [
				[[0, 3.480601041935e-3, 0], [1.000000000000e0, 3.476960356001e-3, 0], 2.876075357816e2],
				[[4.740560552964e-1, 0, 0], [1.000000000000e0, 2.230396439987e-4, 0], 4.483507873632e3]
			],
			toDiode: [
				[[1.020054539019e0, 1.122199353313e-1, 0], [1.000000000000e0, 1.122199399034e-1, 0], 8.911072317991e0],
				[[1.129193697169e0, 2.335601060775e-4, 0], [1.000000000000e0, 2.335600965617e-4, 0], 4.281553290657e3]
			],
			postA: [
				[[9.587937297255e-1, 1.258815751093e-3, 2.290293954744e-6], [1.000000000000e0, 5.852923899480e-4, 2.298269174514e-6], 6.596287162363e2],
				[[1.499412785540e0, 1.057086013806e-4, 0], [1.000000000000e0, 2.068636364380e-4, 0], 4.834102393340e3],
				[[6.323549401884e-1, 4.314759116762e-5, 7.749202868076e-10], [1.000000000000e0, 2.035692224452e-5, 1.111280146739e-9], 2.999771827937e4]
			]
			//# fixed-end
		)
	}
}
