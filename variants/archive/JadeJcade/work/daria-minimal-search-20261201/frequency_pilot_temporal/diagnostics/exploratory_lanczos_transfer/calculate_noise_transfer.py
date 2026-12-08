#!/usr/bin/env python3.11
"""Post-hoc, read-only audit of the retained TwoLFM noise transfer.

This is not a preregistered diagnostic and does not define a receiver.  It
propagates unit-variance proper complex white noise through the frozen
TwoLFM correction and the ordinary post-CP OFDM FFT for one authenticated
case.  All parameters below were read from the retained, receipt-authenticated
LFM trace before this calculation was written.
"""

import cmath
import math


LFM_TRACE_SHA256 = (
    "fde39d6e6628acbba8a7f1a5dd90bf383399fc05fb21796b60af3f1464040200"
)
CASE_ID = "p025-snr12-red1-h1-f42"

FFT_LENGTH = 1024
CYCLIC_PREFIX = 512
SYMBOL_COUNT = 5
SAMPLE_RATE_HZ = 9600.0
PAYLOAD_START = 960
INPUT_SAMPLES = 10024

# Retained TwoLFM acquisition estimates.
TIMING_SAMPLES = 11.058642131150556
TIME_SCALE = 0.9999065639854493
FREQUENCY_OFFSET_HZ = 2.336118641382834

# Julia FFT indices [1, 512, 513, 514] converted to zero-based indices.
INACTIVE_BINS = (0, 511, 512, 513)
SELECTED_RESIDUAL_CFO_SUBCARRIERS = 0.0

# Already observed before this post-hoc calculation was requested.
OBSERVED_NAIVE_RATIO = 0.4196549499191603


def sinc(value):
    if value == 0.0:
        return 1.0
    return math.sin(math.pi * value) / (math.pi * value)


def interpolation_row(coordinate):
    """Match frozen TrackingDiagnostics._sinc_sample exactly."""
    nearest = round(coordinate)
    tolerance = 8.0 * 2.220446049250313e-16 * max(abs(coordinate), 1.0)
    if abs(coordinate - nearest) <= tolerance:
        return [(nearest, 1.0)] if 0 <= nearest < INPUT_SAMPLES else []

    center = math.floor(coordinate)
    raw = []
    denominator = 0.0
    for source_index in range(center - 15, center + 17):
        distance = coordinate - source_index
        weight = sinc(distance) * sinc(distance / 16.0)
        raw.append((source_index, weight))
        denominator += weight
    return [
        (source_index, weight / denominator)
        for source_index, weight in raw
        if 0 <= source_index < INPUT_SAMPLES
    ]


def fft_row(symbol, fft_bin):
    """Sparse row of F B_s D A from raw receive noise to one FFT bin."""
    first_payload_index = symbol * (FFT_LENGTH + CYCLIC_PREFIX) + CYCLIC_PREFIX
    coefficients = {}
    for fft_time in range(FFT_LENGTH):
        payload_index = first_payload_index + fft_time
        coordinate = TIMING_SAMPLES + TIME_SCALE * (PAYLOAD_START + payload_index)
        phase = cmath.exp(-2j * math.pi * fft_bin * fft_time / FFT_LENGTH)
        phase *= cmath.exp(
            -2j * math.pi * FREQUENCY_OFFSET_HZ * coordinate / SAMPLE_RATE_HZ
        )
        # The authenticated receiver selected zero residual CFO, so no second
        # phase ramp is present in this case.
        for source_index, weight in interpolation_row(coordinate):
            coefficients[source_index] = (
                coefficients.get(source_index, 0.0j) + phase * weight
            )
    return coefficients


def covariance(left, right):
    """Normalized covariance: row(left) row(right)^H / FFT_LENGTH."""
    return sum(
        value * right.get(source_index, 0.0j).conjugate()
        for source_index, value in left.items()
    ) / FFT_LENGTH


def main():
    rows_by_symbol = []
    covariance_by_symbol = []
    for symbol in range(SYMBOL_COUNT):
        rows = [fft_row(symbol, fft_bin) for fft_bin in INACTIVE_BINS]
        rows_by_symbol.append(rows)
        covariance_by_symbol.append(
            [[covariance(left, right) for right in rows] for left in rows]
        )

    gains = [
        [matrix[index][index].real for index in range(len(INACTIVE_BINS))]
        for matrix in covariance_by_symbol
    ]
    pooled_expected_gain = sum(map(sum, gains)) / (
        SYMBOL_COUNT * len(INACTIVE_BINS)
    )

    # For proper complex Gaussian noise,
    # Cov(|Y_i|^2, |Y_j|^2) = |Cov(Y_i,Y_j)|^2.
    pooled_variance = sum(
        abs(matrix[left][right]) ** 2
        for matrix in covariance_by_symbol
        for left in range(len(INACTIVE_BINS))
        for right in range(len(INACTIVE_BINS))
    ) / (SYMBOL_COUNT * len(INACTIVE_BINS)) ** 2
    pooled_standard_deviation = math.sqrt(pooled_variance)

    bin_means = [
        sum(row[index] for row in gains) / SYMBOL_COUNT
        for index in range(len(INACTIVE_BINS))
    ]

    print("kind=exploratory_posthoc_lanczos_noise_transfer")
    print(f"case_id={CASE_ID}")
    print(f"lfm_trace_sha256={LFM_TRACE_SHA256}")
    print(f"timing_samples={TIMING_SAMPLES!r}")
    print(f"time_scale={TIME_SCALE!r}")
    print(f"frequency_offset_hz={FREQUENCY_OFFSET_HZ!r}")
    print(f"selected_residual_cfo_subcarriers={SELECTED_RESIDUAL_CFO_SUBCARRIERS!r}")
    for symbol, row in enumerate(gains, 1):
        rendered = ",".join(f"{value:.12f}" for value in row)
        print(f"symbol_{symbol}_inactive_bin_gains={rendered}")
        print(f"symbol_{symbol}_pooled_gain={sum(row) / len(row):.12f}")
    print("inactive_bin_mean_gains=" + ",".join(f"{x:.12f}" for x in bin_means))
    print(f"pooled_expected_gain={pooled_expected_gain:.15f}")
    print(f"pooled_noise_only_standard_deviation={pooled_standard_deviation:.15f}")
    print(f"observed_naive_ratio={OBSERVED_NAIVE_RATIO:.16f}")
    print(
        "observed_minus_expected_standard_deviations="
        f"{(OBSERVED_NAIVE_RATIO - pooled_expected_gain) / pooled_standard_deviation:.15f}"
    )
    print(
        "posthoc_transfer_normalized_ratio="
        f"{OBSERVED_NAIVE_RATIO / pooled_expected_gain:.15f}"
    )
    print(
        "exact_twenty_row_energy_denominator="
        f"{FFT_LENGTH * SYMBOL_COUNT * len(INACTIVE_BINS) * pooled_expected_gain:.15f}"
    )


if __name__ == "__main__":
    main()
