# DARIA V6 paper

[Read the paper](short_paper_daria_v6.pdf).

This is the current **16-page draft through Section VII, Results**, including
references. The conclusion has not yet been written. The manuscript, diagrams,
results table, figures and data are published without changing their source
bytes. This upload does not introduce new receiver measurements.

## Contents and PDF build

`short_paper_daria_v6.tex` assembles the abstract, introduction, core problem,
receiver iteration with its integrated worked example, coded-frame extension,
alternative receivers, evaluation protocol and results. All included TeX files
and the three plot PDFs are in this directory. The earlier frontmatter-only
review copy, inactive section layout and LaTeX auxiliary files are omitted.

With a TeX installation providing `IEEEtran`, `latexmk`, and the packages named
in the main source, run from this directory:

```sh
latexmk -pdf -interaction=nonstopmode -halt-on-error short_paper_daria_v6.tex
```

The supplied PDF is the original reviewed draft. `SHA256SUMS` covers the
publication files other than itself; verify the untouched download before
rebuilding, because a rebuild can change PDF metadata:

```sh
sha256sum -c SHA256SUMS
```

## Results and provenance

The measured results remain the archived **N=1024, rate-1/4 paper-DARIA/S1**
comparison, not a new S2 campaign. `data/` contains the condition aggregates,
received-sample comparison records, summary and original source-hash manifest.
`figures/` contains the corresponding frozen BER plots. The manuscript retains
its comparison qualifications, including the historical H2/H3 Partial FFT
received-sample differences and the recorded development-test outcomes.

Before publication, the original workspace's `build_results.py --check`
authenticated 79 source artifacts and all 2,880 receiver/condition rows, each
containing 47 frames. That workspace helper depends on sibling archive paths;
it is not included as a purported standalone regeneration tool. Compiling this
paper uses the frozen assets and does not require recordings or receiver runs.
The original [paper implementation and evidence](../paper_v4/README.md) and
[result-verification instructions](../docs/RESULTS_GUIDE.md#verify-and-regenerate)
remain available separately. The original path names in `data/provenance.json`
describe the audited workspace; they are not download locations.

## S2 follow-up request

The publication commit asks other machines to check existing completed and
running work before undertaking updated S2 runs for N=1024/rate 1/2 and
N=2048/rates 1/4 and 1/2. See the [full request](S2_RUN_REQUEST.md).
Publishing a request does not acknowledge or launch jobs on another machine.

The updated S2 implementation preserves the paper objective and update order;
its [run007 validation](../experiments/receiver-compatibility-n1024/README.md#validation)
covers 36 inputs at N=1024, rate 1/4. The other configurations require geometry
validation before a full campaign. Run007 forced 50 updates with early exit
disabled; the paper permits acceptance before its 50-iteration cap.

This publication adds no blanket licence and does not change the notices or
publication boundaries of the archived code and data.
