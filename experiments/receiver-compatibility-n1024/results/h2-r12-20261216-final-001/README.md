# H2: N=1024, code rate 1/2

DARIA s2-log and IRIS-BP each have 9,024 completed cases, 192 complete capture/SNR cells and 48 complete SNR aggregates. Every decoded case stays in the BER denominator, including rejected words. BER is total payload errors divided by total payload bits.

The original 8,987 DARIA and 8,272 IRIS cases are preserved from the exact published records. This continuation adds only 37 DARIA and 752 IRIS cases. Among the 752 physical inputs, 715 exactly reproduce the five physical hashes recorded by the earlier DARIA run; the remaining 37 are newly registered inputs. Both receivers use the same five physical-input hashes for all 9,024 cases. No historical-equivalence claim is made for the new 37. Canonical and runtime configuration bytes have different schema versions, retained separately.

The 789 new saved states were freshly SHA-verified; original remote states rely on the preserved publisher audits and are not claimed freshly rehashed. Each receiver passed its two-case native/optimized full-state check. Scientific kernel hashes and native settings are retained; no cross-platform state equality or speed ranking is claimed. The first bootstrap failure is preserved. H1 N=2048 remained paused during this H2 run.

Raw waveforms, payload arrays and binary solver states remain local, excluded from this Git package. Source/config/control evidence and receipt/marker archives are included. `SHA256.json` seals all ordinary package files.

Verify without Julia or the original run directories:

```sh
python3.11 -B verify_package.py .
```
