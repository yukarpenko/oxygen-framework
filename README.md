# oxygen_framework

Event-by-event hybrid simulation chain

    TRENTo3D  →  vHLLE  →  smash-hadron-sampler  →  SMASH

with scripts to run a single event or submit an ensemble to a PBS or SLURM cluster.

## Installation

```bash
git clone <this repository> oxygen_framework
cd oxygen_framework
bash initialize.sh
```

`initialize.sh` downloads and builds TRENTo3D, vHLLE (+ `vhlle_params`), Pythia 8, Eigen, SMASH and
smash-hadron-sampler inside this directory. It also writes

- `framework.env`: records `FRAMEWORK_ROOT` (the absolute path of this directory), which `config.sh`
  and the run scripts read, so no paths need editing;
- `eos -> vhlle_params/eos`: vHLLE opens its EoS tables as `eos/Laine_nf3.dat` etc. relative to its
  working directory, and the chain starts vHLLE from here;
- `results/`: the default output directory.

Prerequisites: C++17 compiler, cmake ≥ 3.9, make, GSL, Boost (filesystem, program_options, system),
git, wget. See the header of `initialize.sh` for details. Re-running it is safe; if the directory is
moved, re-run it (or edit `framework.env`).

## Running

Physics, grid and batch settings are in `config.sh`.

```bash
bash run_single_chain.sh 1          # one hydro event, output in results/event_00001/
bash submit_ensemble.sh             # NEVENTS events as a PBS/SLURM array job
```

Both scripts accept an alternative config file as the last argument, which may live outside this
directory, e.g. `bash submit_ensemble.sh ~/runs/OO_config.sh`. Set `OUTPUT_BASE` in the config (or
the environment) to write results elsewhere.
