#!/bin/bash
###############################################################################
#  run_single_chain.sh
#
#  Runs one complete simulation chain for a single hydrodynamic event:
#
#    TRENTo3D  →  vHLLE  →  smash-hadron-sampler  →  SMASH  (× Nhad times)
#
#  Usage:
#      ./run_single_chain.sh  <event_id>  [path/to/config.sh]
#
#  <event_id>   — integer label for this hydro event (e.g. 1, 2, …)
#  config.sh    — optional; defaults to config.sh in the script's directory.
#
#  The script creates all required input/config files on the fly, runs every
#  stage of the chain, and copies the final SMASH output to persistent storage.
#  Intermediate products (hydro evolution, freeze-out surface) are placed on
#  the node-local SCRATCH filesystem when available.
#
#  The framework location is read from framework.env (written by
#  initialize.sh) in this script's directory.
###############################################################################
set -euo pipefail

# ─── Resolve paths ──────────────────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EVENT_ID="${1:?Usage: $0 <event_id> [config.sh]}"
CONFIG="${2:-${SCRIPT_DIR}/config.sh}"

# Framework root: always taken from the framework.env next to this script,
# so that a FRAMEWORK_ROOT inherited from another framework cannot leak in.
if [[ ! -f "${SCRIPT_DIR}/framework.env" ]]; then
    echo "ERROR: ${SCRIPT_DIR}/framework.env not found — run 'bash initialize.sh' first." >&2
    exit 1
fi
source "${SCRIPT_DIR}/framework.env"
export FRAMEWORK_ROOT

if [[ ! -f "${CONFIG}" ]]; then
    echo "ERROR: config file not found: ${CONFIG}" >&2
    exit 1
fi
# Absolute path (recorded in run_info.txt; stages below change directory)
CONFIG="$(cd "$(dirname "${CONFIG}")" && pwd)/$(basename "${CONFIG}")"
source "${CONFIG}"

printf '=%.0s' {1..72}; echo
echo "  run_single_chain.sh   event_id = ${EVENT_ID}"
echo "  config = ${CONFIG}"
printf '=%.0s' {1..72}; echo

# ─── Runtime library path ──────────────────────────────────────────────────
# SMASH and the hadron sampler are linked against Pythia.  The Pythia shared
# libraries must be on LD_LIBRARY_PATH at runtime.
if [[ -d "${PYTHIA_DIR}/lib" ]]; then
    export LD_LIBRARY_PATH="${PYTHIA_DIR}/lib${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}"
    echo "LD_LIBRARY_PATH updated with Pythia: ${PYTHIA_DIR}/lib"
fi

# ─── Sanity-check binaries ─────────────────────────────────────────────────
for BIN_VAR in TRENTO3D_BIN VHLLE_BIN SAMPLER_BIN SMASH_BIN; do
    BIN_PATH="${!BIN_VAR}"
    if [[ ! -x "${BIN_PATH}" ]]; then
        echo "ERROR: binary not found or not executable: ${BIN_VAR}=${BIN_PATH}" >&2
        exit 1
    fi
done

# vHLLE reads its EoS tables from eos/ relative to its working directory;
# it is started from FRAMEWORK_ROOT, where initialize.sh put the eos symlink.
if [[ ! -f "${FRAMEWORK_ROOT}/eos/Laine_nf3.dat" ]]; then
    echo "ERROR: EoS tables not found in ${FRAMEWORK_ROOT}/eos/ — re-run 'bash initialize.sh'." >&2
    exit 1
fi

# ─── Set up working directories ────────────────────────────────────────────
# Persistent output directory for this event
EVENT_TAG="$(printf 'event_%05d' "${EVENT_ID}")"
OUTDIR="${OUTPUT_BASE}/${EVENT_TAG}"
mkdir -p "${OUTDIR}"
OUTDIR="$(cd "${OUTDIR}" && pwd)"   # absolute, in case OUTPUT_BASE is relative

# Temporary (scratch) directory for bulky intermediate files.
# Strategy:
#   1. If the cluster-provided SCRATCH variable is set and points to an
#      existing directory, create a subdirectory there.
#   2. Otherwise fall back to a "scratch" subdirectory inside OUTDIR.
SCRATCH_ROOT="${!SCRATCH_VAR:-}"
if [[ -n "${SCRATCH_ROOT}" && -d "${SCRATCH_ROOT}" ]]; then
    WORKDIR="${SCRATCH_ROOT}/${EVENT_TAG}_$$"
    echo "Using cluster SCRATCH: ${WORKDIR}"
else
    WORKDIR="${OUTDIR}/scratch"
    echo "No SCRATCH available — using local workdir: ${WORKDIR}"
fi
mkdir -p "${WORKDIR}"
WORKDIR="$(cd "${WORKDIR}" && pwd)"

# Subdirectories inside the workdir
TRENTO_OUT="${WORKDIR}/trento3d"
HYDRO_OUT="${WORKDIR}/hydro"
SAMPLER_OUT="${WORKDIR}/sampler"
mkdir -p "${TRENTO_OUT}" "${HYDRO_OUT}" "${SAMPLER_OUT}"

# Clean up scratch on exit (only if it is truly on scratch, not inside OUTDIR)
cleanup() {
    if [[ -n "${SCRATCH_ROOT}" && -d "${SCRATCH_ROOT}" && -d "${WORKDIR}" ]]; then
        echo "Cleaning up scratch: ${WORKDIR}"
        rm -rf "${WORKDIR}"
    fi
}
trap cleanup EXIT

# ─── Helper: elapsed-time printer ──────────────────────────────────────────
T0=${SECONDS}
stage_time() {
    local now=${SECONDS}
    printf "  [%s done — elapsed %d s, total %d s]\n" "$1" "$(( now - T_STAGE ))" "$(( now - T0 ))"
}

###############################################################################
#  STAGE 1 :  TRENTo3D — generate one event-by-event initial condition
###############################################################################
echo ""; echo ">>> STAGE 1: TRENTo3D initial state"
T_STAGE=${SECONDS}

# TRENTo3D writes the density profile into a numbered file (0.dat) inside
# the output directory specified with -o.
TRENTO_IC_FILE="${TRENTO_OUT}/0.dat"

"${TRENTO3D_BIN}" \
    ${PROJ} ${TARG} 1 \
    -e ${BEAM_ENERGY} \
    --xy-max=${XY_MAX} \
    --xy-step=${XY_STEP} \
    --eta-max=${ETA_MAX} \
    --eta-step=${ETA_STEP} \
    -p ${TRENTO_P} \
    -k ${TRENTO_K} \
    -w ${TRENTO_W} \
    -m ${TRENTO_MEAN_COEFF} \
    -s ${TRENTO_STD_COEFF} \
    -t ${TRENTO_SKEW_COEFF} \
    -r ${TRENTO_SKEW_TYPE} \
    -j ${TRENTO_JACOBIAN} \
    -n ${TRENTO_NORM} \
    -o "${TRENTO_OUT}"

# Verify that the file is non-empty
if [[ ! -s "${TRENTO_IC_FILE}" ]]; then
    echo "ERROR: TRENTo3D produced empty output." >&2
    exit 1
fi

stage_time "TRENTo3D"

###############################################################################
#  STAGE 2 :  vHLLE — relativistic viscous hydrodynamics
###############################################################################
echo ""; echo ">>> STAGE 2: vHLLE hydrodynamics"
T_STAGE=${SECONDS}

# --- Generate vHLLE parameter file on the fly --------------------------------
VHLLE_PARAM_FILE="${WORKDIR}/vhlle_params.txt"
cat > "${VHLLE_PARAM_FILE}" <<PARAMS
! vHLLE parameter file — auto-generated by run_single_chain.sh
! event_id = ${EVENT_ID}
!
! EoS tables are read from eos/ in the working directory (FRAMEWORK_ROOT)
eosType      ${EOS_TYPE}
eosTypeHadron ${EOS_TYPE_HADRON}
icModel      ${VHLLE_IC_MODEL}
!
nx    ${NX}
ny    ${NY}
nz    ${NZ}
xmin  ${XMIN}
xmax  ${XMAX}
ymin  ${YMIN}
ymax  ${YMAX}
etamin  ${ETAMIN}
etamax  ${ETAMAX}
!
tau0    ${TAU0}
tauMax  ${TAU_MAX}
dtau    ${DTAU}
!
etaS   ${ETA_OVER_S}
zetaS  ${ZETA_OVER_S}
!
e_crit  ${E_CRIT}
!
Rg     ${RG}
PARAMS

# --- Run vHLLE ---------------------------------------------------------------
# Run from FRAMEWORK_ROOT so that eos/Laine_nf3.dat etc. resolve; all other
# paths passed here are absolute, and vHLLE writes only into -outputDir.
(
    cd "${FRAMEWORK_ROOT}"
    "${VHLLE_BIN}" \
        -params "${VHLLE_PARAM_FILE}" \
        -system "${SYSTEM_TAG}" \
        -ISinput "${TRENTO_IC_FILE}" \
        -outputDir "${HYDRO_OUT}"
)

# The freeze-out hypersurface is the key deliverable of this stage.
# vHLLE writes it as  freezeout.dat  inside the output directory.
FREEZEOUT_FILE="${HYDRO_OUT}/freezeout.dat"
if [[ ! -s "${FREEZEOUT_FILE}" ]]; then
    echo "ERROR: vHLLE did not produce a freeze-out surface." >&2
    exit 1
fi

stage_time "vHLLE"

###############################################################################
#  STAGE 3 :  smash-hadron-sampler — particlization
###############################################################################
echo ""; echo ">>> STAGE 3: smash-hadron-sampler (${NHAD} events)"
T_STAGE=${SECONDS}

# --- Generate sampler config --------------------------------------------------
# Config key names follow the sampler 3.0+ convention (see CHANGELOG.md):
#   surface  → surface_file
#   spectra_dir → output_dir
# Particle table and decaymodes are no longer config-file keys; the sampler
# gets particle information from the linked SMASH library.
SAMPLER_CONFIG="${WORKDIR}/sampler_config"
cat > "${SAMPLER_CONFIG}" <<SCONF
! smash-hadron-sampler config — auto-generated by run_single_chain.sh
! event_id = ${EVENT_ID}
!
surface_file          ${FREEZEOUT_FILE}
output_dir            ${SAMPLER_OUT}
number_of_events      ${NHAD}
ecrit                 ${E_CRIT}
shear                 ${SAMPLER_SHEAR}
bulk                  ${SAMPLER_BULK}
SCONF

# Sampler 3.0+ uses --config (or -c) to specify the config file.
"${SAMPLER_BIN}" --config "${SAMPLER_CONFIG}"

# The sampler always writes the output into:
#   ${SAMPLER_OUT}/particle_lists.oscar
SAMPLER_OUTPUT="${SAMPLER_OUT}/particle_lists.oscar"
if [[ ! -s "${SAMPLER_OUTPUT}" ]]; then
    echo "ERROR: sampler did not produce ${SAMPLER_OUTPUT}" >&2
    ls -la "${SAMPLER_OUT}/" >&2
    exit 1
fi
echo "Sampler output: ${SAMPLER_OUTPUT}"

# --- Rename for SMASH List modus ----------------------------------------------
# SMASH constructs input filenames as  <File_Prefix><file_id>.
# With  File_Prefix = "particle_lists_"  and  Shift_Id = 0,
# SMASH will look for:  particle_lists_0, particle_lists_1, …
# Since we have a single file containing all Nhad events, we rename it
# to  particle_lists_0.
mv "${SAMPLER_OUTPUT}" "${SAMPLER_OUT}/particle_lists_0"
echo "Renamed for SMASH: particle_lists_0"

stage_time "sampler"

###############################################################################
#  STAGE 4 :  SMASH — hadronic afterburner (rescatterings + decays)
###############################################################################
echo ""; echo ">>> STAGE 4: SMASH afterburner (${NHAD} events)"
T_STAGE=${SECONDS}

SMASH_OUTDIR="${OUTDIR}/smash_output"
mkdir -p "${SMASH_OUTDIR}"

# --- Generate SMASH config file -----------------------------------------------
# Notes:
#   - Since SMASH 3.3, the "Version" key is no longer accepted in the config.
#   - Particle/decaymodes tables are found automatically by SMASH from its
#     built-in defaults; no -p / -d flags are needed.
SMASH_CONFIG="${WORKDIR}/smash_config.yaml"
cat > "${SMASH_CONFIG}" <<YCONF
Logging:
  default: WARN

General:
  Modus: List
  Delta_Time: 0.1
  End_Time: ${SMASH_END_TIME}
  Randomseed: -1
  Nevents: ${NHAD}

Output:
  Output_Interval: 10.0
  Particles:
    Format: ["Oscar2013"]
  Collisions:
    Format: ["Oscar2013"]

Modi:
  List:
    File_Directory: "${SAMPLER_OUT}"
    File_Prefix: "particle_lists_"
    Shift_Id: 0
YCONF

"${SMASH_BIN}" \
    -i "${SMASH_CONFIG}" \
    -o "${SMASH_OUTDIR}"

stage_time "SMASH"

###############################################################################
#  Copy additional outputs to persistent storage
###############################################################################
echo ""; echo ">>> Finalizing"

# Copy the sampler output (particle lists before SMASH) to OUTDIR for reference
cp "${SAMPLER_OUT}/particle_lists_0" "${OUTDIR}/sampler_particles.oscar" 2>/dev/null || true

# Copy the vHLLE freeze-out surface (useful for cross-checks)
cp "${FREEZEOUT_FILE}" "${OUTDIR}/freezeout.dat" 2>/dev/null || true

# Copy the TRENTo3D initial condition
cp "${TRENTO_IC_FILE}" "${OUTDIR}/ic_trento3d.dat" 2>/dev/null || true

# Copy generated config files for reproducibility
cp "${VHLLE_PARAM_FILE}" "${OUTDIR}/" 2>/dev/null || true
cp "${SAMPLER_CONFIG}"    "${OUTDIR}/" 2>/dev/null || true
cp "${SMASH_CONFIG}"      "${OUTDIR}/" 2>/dev/null || true

# Record metadata for reproducibility
cat > "${OUTDIR}/run_info.txt" <<INFO
event_id      = ${EVENT_ID}
date          = $(date -Iseconds)
hostname      = $(hostname)
config        = ${CONFIG}
framework_root = ${FRAMEWORK_ROOT}
trento3d_bin  = ${TRENTO3D_BIN}
vhlle_bin     = ${VHLLE_BIN}
sampler_bin   = ${SAMPLER_BIN}
smash_bin     = ${SMASH_BIN}
smash_version = ${SMASH_VERSION}
pythia_dir    = ${PYTHIA_DIR}
workdir       = ${WORKDIR}
scratch_var   = ${SCRATCH_VAR} = ${!SCRATCH_VAR:-<unset>}
LD_LIBRARY_PATH = ${LD_LIBRARY_PATH:-<unset>}
INFO

TOTAL_TIME=$(( SECONDS - T0 ))
echo ""
printf '=%.0s' {1..72}; echo
echo "  Event ${EVENT_ID} completed in ${TOTAL_TIME} s"
echo "  Output: ${OUTDIR}"
printf '=%.0s' {1..72}; echo
