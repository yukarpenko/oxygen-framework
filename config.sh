#!/bin/bash
###############################################################################
#  config.sh — shared configuration for the TRENTo3D + vHLLE + sampler + SMASH
#               simulation chain
#
#  Source this file from run_single_chain.sh or submit_ensemble.sh.
#  All paths, physics parameters, and grid settings live here.
#  No path needs editing: everything is derived from FRAMEWORK_ROOT, which
#  initialize.sh records in framework.env.
###############################################################################

# ─── Framework root ─────────────────────────────────────────────────────────
# The run scripts load framework.env from their own directory and export
# FRAMEWORK_ROOT before sourcing this file, so a copy of config.sh kept
# elsewhere works too.  When this file is sourced directly, framework.env is
# looked up next to it or in a parent directory.
if [[ -z "${FRAMEWORK_ROOT:-}" ]]; then
    _d="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    while [[ "${_d}" != "/" ]]; do
        if [[ -f "${_d}/framework.env" ]]; then
            source "${_d}/framework.env"
            break
        fi
        _d="$(dirname "${_d}")"
    done
    unset _d
fi
if [[ -z "${FRAMEWORK_ROOT:-}" ]]; then
    echo "ERROR: FRAMEWORK_ROOT is not set and framework.env was not found." >&2
    echo "       Run 'bash initialize.sh' in the framework directory first." >&2
    return 1 2>/dev/null || exit 1
fi

# ─── Installation base directory ────────────────────────────────────────────
# Where the codes were built by initialize.sh (the framework root).
# All binary/library paths below are derived from it, but can also be
# overridden individually via environment variables.
INSTALL_DIR="${INSTALL_DIR:-${FRAMEWORK_ROOT}}"

# ─── Paths to compiled binaries ─────────────────────────────────────────────
TRENTO3D_BIN="${TRENTO3D_BIN:-${INSTALL_DIR}/trento3d/build/src/trento3d}"
VHLLE_BIN="${VHLLE_BIN:-${INSTALL_DIR}/vhlle/hlle_visc}"
SAMPLER_BIN="${SAMPLER_BIN:-${INSTALL_DIR}/smash-hadron-sampler/build/sampler}"
SMASH_BIN="${SMASH_BIN:-${INSTALL_DIR}/smash/build/smash}"

# ─── Pythia runtime path ───────────────────────────────────────────────────
# SMASH and the hadron sampler link against Pythia.  At runtime, the Pythia
# shared/static libraries must be locatable via LD_LIBRARY_PATH.
# (The version must match PYTHIA_VERSION in initialize.sh.)
PYTHIA_DIR="${PYTHIA_DIR:-${INSTALL_DIR}/pythia8316}"

# ─── SMASH / sampler version info (for metadata only) ──────────────────────
# Note: since SMASH 3.3, the Version key is no longer accepted in the config
# YAML.  This variable is recorded in run_info.txt for reproducibility only.
SMASH_VERSION="3.3"

# ─── Auxiliary data needed by vHLLE ─────────────────────────────────────────
# vHLLE opens its EoS tables as eos/<file> relative to its working directory.
# initialize.sh creates the symlink  ${FRAMEWORK_ROOT}/eos -> vhlle_params/eos
# and run_single_chain.sh starts vHLLE from ${FRAMEWORK_ROOT}.
# Sample vHLLE parameter files (reference only, not used by the run scripts):
VHLLE_PARAMS_DIR="${VHLLE_PARAMS_DIR:-${INSTALL_DIR}/vhlle_params/params}"

# ─── Top-level output directory (persistent storage) ────────────────────────
# Each hydro event will produce a subdirectory  event_XXXXX/  inside here.
# Override with an absolute path (e.g. on a storage volume) if preferred.
OUTPUT_BASE="${OUTPUT_BASE:-${FRAMEWORK_ROOT}/results}"

# ─── Collision system ───────────────────────────────────────────────────────
PROJ="Pb"                  # projectile species (TRENTo3D notation)
TARG="Pb"                  # target species
BEAM_ENERGY=5020            # sqrt(s_NN) in GeV
SYSTEM_TAG="LHC5020"       # vHLLE -system tag (see icTrento3d.cpp)

# ─── TRENTo3D parameters ───────────────────────────────────────────────────
# Transverse grid  (shared with vHLLE)
XY_MAX=10.0                # fm, transverse extent  [-XY_MAX, +XY_MAX]
XY_STEP=0.2                # fm, transverse step
# Longitudinal grid
ETA_MAX=8.0                # space-time rapidity extent [-ETA_MAX, +ETA_MAX]
ETA_STEP=0.2               # rapidity step
# Reduced-thickness parameter
TRENTO_P=0.0               # generalized mean parameter  (p=0 → geometric)
TRENTO_K=1.4               # fluctuation parameter
TRENTO_W=0.51              # nucleon width [fm]
# Longitudinal profile
TRENTO_MEAN_COEFF=1.0      # rapidity mean coefficient  mu_0
TRENTO_STD_COEFF=3.0       # rapidity std coefficient   sigma_0
TRENTO_SKEW_COEFF=0.0      # rapidity skew coefficient  gamma_0
TRENTO_SKEW_TYPE=1          # 1=relative, 2=absolute, else=no skewness
TRENTO_JACOBIAN=0.8         # <pT/mT> for Jacobian  dy/deta
# Normalization (overall entropy density prefactor)
TRENTO_NORM=18.0            # adjust to match dN/deta at midrapidity

# ─── vHLLE hydro parameters ────────────────────────────────────────────────
# Equation of state
EOS_TYPE=0                  # 0=Laine, 1=chiral, 2=1st-order PT
EOS_TYPE_HADRON=1           # 0=PDG hadron EoS, 1=SMASH hadron EoS
# Initial-condition model selection inside vHLLE
VHLLE_IC_MODEL=8            # 8 = TRENTo3D input (see icTrento3d.cpp)
# Transport coefficients
ETA_OVER_S=0.12             # shear viscosity  eta/s
ZETA_OVER_S=0.0             # bulk viscosity parameter  (0=off)
# Freeze-out
E_CRIT=0.5                  # freeze-out energy density [GeV/fm^3]
# Hydrodynamic grid  (should be consistent with TRENTo3D grid)
NX=101                      # number of cells in x
NY=101                      # number of cells in y
NZ=81                       # number of cells in eta_s
XMIN=-10.0                  # fm
XMAX=10.0
YMIN=-10.0
YMAX=10.0
ETAMIN=-8.0
ETAMAX=8.0
# Time
TAU0=0.6                    # hydro starting time [fm/c]  (cannot be 0)
TAU_MAX=50.0                # force-stop time [fm/c]
DTAU=0.05                   # time step [fm/c]
# Initial-state deposition
RG=0.0                      # Gaussian smearing radius (0 = take from TRENTo grid)

# ─── Hadron sampler parameters ──────────────────────────────────────────────
NHAD=100                    # number of hadronic events per hydro event
SAMPLER_SHEAR=1             # 1 = surface contains pi^{mu nu}
SAMPLER_BULK=0              # 1 = surface contains Pi_bulk

# ─── SMASH parameters ──────────────────────────────────────────────────────
SMASH_END_TIME=2000.0       # SMASH afterburner end time [fm/c]

# ─── Cluster / SCRATCH handling ─────────────────────────────────────────────
# Many clusters provide a fast local scratch filesystem on each node.
# Common environment variable names:  SCRATCHDIR, SCRATCH, TMPDIR
# The variable SCRATCH_VAR below tells the framework which env-var to check.
SCRATCH_VAR="SCRATCHDIR"    # name of the env-variable set by the batch system

# ─── PBS / SLURM settings (used by submit_ensemble.sh) ─────────────────────
BATCH_SYSTEM="pbs"          # "pbs" or "slurm"
QUEUE="default"             # queue / partition name
WALLTIME="24:00:00"         # wall-clock limit per job
NCPUS=1                     # CPUs per single-chain job
MEM="4gb"                   # memory per job
NEVENTS=100                 # total number of hydro events to run
EVENTS_PER_JOB=1            # hydro events per array-task (usually 1)
