#!/usr/bin/env python3
"""Independent equation-level checks; no replay data or receiver is loaded."""

import math
import unittest


DELTA = 0.926
SQRT2 = math.sqrt(2.0)


def loss(energy):
    return 2.0 * energy / (1.0 + math.sqrt(1.0 + energy / DELTA**2))


def weight(energy):
    return 1.0 / math.sqrt(1.0 + energy / DELTA**2)


def symbols(bits):
    return [(1.0 - 2.0 * bits[2*j] +
             1j * (1.0 - 2.0 * bits[2*j+1])) / SQRT2
            for j in range(len(bits) // 2)]


def observation(channel, bits, received, variance):
    x = symbols(bits)
    residual = sum(c * z for c, z in zip(channel, x)) - received
    variances = [1.0 - abs(z)**2 for z in x]
    energy = (abs(residual)**2 +
              sum(abs(c)**2 * v for c, v in zip(channel, variances))) / variance
    return energy, residual, x, variances


def observation_gradients(channel, bits, received, variance):
    energy, residual, x, variances = observation(channel, bits, received, variance)
    scale = weight(energy) / variance
    channel_gradient = [scale * (z.conjugate() * residual + v * c)
                        for c, z, v in zip(channel, x, variances)]
    bit_gradient = []
    for c, z in zip(channel, x):
        for coefficient in (1.0 / SQRT2, 1j / SQRT2):
            bit_gradient.append(scale * (
                -4.0 * (residual.conjugate() * c * coefficient).real +
                4.0 * abs(c)**2 * (z.conjugate() * coefficient).real))
    return channel_gradient, bit_gradient


def central_difference(function, values, index, direction=1.0, step=1e-6):
    left, right = list(values), list(values)
    left[index] -= step * direction
    right[index] += step * direction
    return (function(right) - function(left)) / (2.0 * step)


class IndependentDerivativeTests(unittest.TestCase):
    def assert_derivative(self, actual, expected):
        self.assertLessEqual(abs(actual - expected),
                             2e-8 * max(1.0, abs(actual), abs(expected)))

    def test_scalar_weight_and_tangent(self):
        for base in (0.0, 0.1, 1.0, 12.0, 1000.0):
            w = weight(base)
            tangent_at_base = w * base + DELTA**2 * (1.0-w)**2 / w
            self.assertAlmostEqual(tangent_at_base, loss(base), places=11)
            for target in (0.0, 0.03, 0.5, 5.0, 90.0, 2000.0):
                tangent = w * target + DELTA**2 * (1.0-w)**2 / w
                self.assertGreaterEqual(tangent + 1e-11, loss(target))
            if base > 0.0:
                h = 1e-5 * max(1.0, base)
                self.assert_derivative((loss(base+h)-loss(base-h))/(2*h), w)

    def test_true_complex_channel_and_bit_gradients(self):
        channel = [0.9+0.4j, -0.3+0.1j, 0.05-0.2j]
        bits = [0.17, 0.81, 0.49, 0.64, 0.93, 0.08]
        received, variance = 0.72-0.91j, 0.38
        g_channel, g_bits = observation_gradients(channel, bits, received, variance)
        channel_loss = lambda values: loss(observation(values, bits, received, variance)[0])
        bit_loss = lambda values: loss(observation(channel, values, received, variance)[0])
        for i, gradient in enumerate(g_channel):
            self.assert_derivative(central_difference(channel_loss, channel, i),
                                   2.0 * gradient.real)
            self.assert_derivative(central_difference(channel_loss, channel, i, 1j),
                                   2.0 * gradient.imag)
        for i, gradient in enumerate(g_bits):
            self.assert_derivative(central_difference(bit_loss, bits, i), gradient)

    def test_unweighted_temporal_and_correction_frequency_gradients(self):
        channel = [0.9+0.4j, -0.3+0.1j, 0.05-0.2j, 0.4+0.7j]
        initial = [0.8+0.5j, -0.2+0.05j, 0.1-0.1j, 0.5+0.6j]
        gain, precision, frequency = 0.8+0.15j, 4.3, 0.2/0.38

        def prior(values):
            temporal = sum(abs(values[i+2]-gain*values[i])**2 for i in (0, 1))
            smoothness = sum(abs((values[i+1]-initial[i+1]) -
                                 (values[i]-initial[i]))**2 for i in (0, 2))
            return precision * temporal + frequency * smoothness

        gradient = [0j] * 4
        for i in (0, 1):
            innovation = channel[i+2] - gain * channel[i]
            gradient[i] -= precision * gain.conjugate() * innovation
            gradient[i+2] += precision * innovation
        for i in (0, 2):
            correction = ((channel[i+1]-initial[i+1]) -
                          (channel[i]-initial[i]))
            gradient[i] -= frequency * correction
            gradient[i+1] += frequency * correction
        for i, value in enumerate(gradient):
            self.assert_derivative(central_difference(prior, channel, i), 2*value.real)
            self.assert_derivative(central_difference(prior, channel, i, 1j), 2*value.imag)

    def test_direction_convention(self):
        truth, terminal, g_control, g_frequency = 1.0, 0.48, -0.2, -0.3
        alignment = -(g_frequency-g_control) * (truth-terminal)
        self.assertGreater(alignment, 0.0)
        step = 1e-4
        direction = truth-terminal
        self.assertLess(step*g_frequency*direction, step*g_control*direction)


if __name__ == "__main__":
    unittest.main(verbosity=2)
