#!/bin/bash
###############################################################################
#  submit_ensemble.sh
#
#  Submits an ensemble of event-by-event hydro simulations to a PBS or SLURM
#  cluster as an array job.  Each array task executes run_single_chain.sh for
#  one (or a few) hydro events.
#
#  Usage:
#      ./submit_ensemble.sh  [path/to/config.sh]
#
#  The number of events, queue, walltime, etc. are read from config.sh.
#  The script generates a job script in OUTPUT_BASE and submits it via
#  qsub / sbatch from that directory, so the batch-system log files are
#  written there as well.  The framework location is read from framework.env
#  (written by initialize.sh) in this script's directory.
###############################################################################
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG="${1:-${SCRIPT_DIR}/config.sh}"

# Framework root: always taken from the framework.env next to this script.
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
# Absolute path: the batch job does not start in the current directory
CONFIG="$(cd "$(dirname "${CONFIG}")" && pwd)/$(basename "${CONFIG}")"
source "${CONFIG}"

# ─── Derived quantities ─────────────────────────────────────────────────────
NJOBS=$(( (NEVENTS + EVENTS_PER_JOB - 1) / EVENTS_PER_JOB ))
CHAIN_SCRIPT="${SCRIPT_DIR}/run_single_chain.sh"

if [[ ! -x "${CHAIN_SCRIPT}" ]]; then
    chmod +x "${CHAIN_SCRIPT}"
fi

echo "Ensemble submission"
echo "  config          = ${CONFIG}"
echo "  total events    = ${NEVENTS}"
echo "  events/job      = ${EVENTS_PER_JOB}"
echo "  array jobs      = ${NJOBS}"
echo "  batch system    = ${BATCH_SYSTEM}"
echo "  queue/partition = ${QUEUE}"
echo "  walltime        = ${WALLTIME}"
echo ""

# ─── Create the output base directory ───────────────────────────────────────
mkdir -p "${OUTPUT_BASE}"
OUTPUT_BASE="$(cd "${OUTPUT_BASE}" && pwd)"   # absolute, in case it is relative

###############################################################################
#  Generate the job script
###############################################################################
JOB_SCRIPT="${OUTPUT_BASE}/job_chain.sh"

if [[ "${BATCH_SYSTEM}" == "pbs" ]]; then
# ─────────────────────────────────────────────────────────────────────────────
#  PBS (Torque / PBS Pro)
# ─────────────────────────────────────────────────────────────────────────────
cat > "${JOB_SCRIPT}" <<'JOBEOF'
#!/bin/bash
#PBS -N t3d_vhlle_smash
#PBS -q __QUEUE__
#PBS -l walltime=__WALLTIME__
#PBS -l select=1:ncpus=__NCPUS__:mem=__MEM__
#PBS -J 1-__NJOBS__

# ── Load your modules here if needed ──
# module load cmake gcc gsl boost root
# module add ...

# Framework location and config (the job does not inherit the submit shell)
export FRAMEWORK_ROOT="__FRAMEWORK_ROOT__"
CONFIG="__CONFIG__"
source "${CONFIG}"

# Compute event IDs for this array task
TASK_ID=${PBS_ARRAY_INDEX}
EVENT_START=$(( (TASK_ID - 1) * __EPJ__ + 1 ))
EVENT_END=$(( TASK_ID * __EPJ__ ))
if (( EVENT_END > __NEVENTS__ )); then
    EVENT_END=__NEVENTS__
fi

# Run the chain for each event assigned to this task
for (( eid=EVENT_START; eid<=EVENT_END; eid++ )); do
    echo "=== PBS array task ${TASK_ID}: running event ${eid} ==="
    __CHAIN_SCRIPT__ "${eid}" "${CONFIG}"
    echo ""
done
JOBEOF

# ── Substitute placeholders ──
sed -i "s|__QUEUE__|${QUEUE}|g"           "${JOB_SCRIPT}"
sed -i "s|__WALLTIME__|${WALLTIME}|g"     "${JOB_SCRIPT}"
sed -i "s|__NCPUS__|${NCPUS}|g"           "${JOB_SCRIPT}"
sed -i "s|__MEM__|${MEM}|g"               "${JOB_SCRIPT}"
sed -i "s|__NJOBS__|${NJOBS}|g"           "${JOB_SCRIPT}"
sed -i "s|__CONFIG__|${CONFIG}|g"         "${JOB_SCRIPT}"
sed -i "s|__EPJ__|${EVENTS_PER_JOB}|g"   "${JOB_SCRIPT}"
sed -i "s|__NEVENTS__|${NEVENTS}|g"       "${JOB_SCRIPT}"
sed -i "s|__CHAIN_SCRIPT__|${CHAIN_SCRIPT}|g" "${JOB_SCRIPT}"
sed -i "s|__FRAMEWORK_ROOT__|${FRAMEWORK_ROOT}|g" "${JOB_SCRIPT}"

echo "Generated PBS job script: ${JOB_SCRIPT}"
echo "Submitting from ${OUTPUT_BASE} (job logs will be written there)..."
( cd "${OUTPUT_BASE}" && qsub "${JOB_SCRIPT}" )

elif [[ "${BATCH_SYSTEM}" == "slurm" ]]; then
# ─────────────────────────────────────────────────────────────────────────────
#  SLURM
# ─────────────────────────────────────────────────────────────────────────────
cat > "${JOB_SCRIPT}" <<'JOBEOF'
#!/bin/bash
#SBATCH --job-name=t3d_vhlle_smash
#SBATCH --partition=__QUEUE__
#SBATCH --time=__WALLTIME__
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=__NCPUS__
#SBATCH --mem=__MEM__
#SBATCH --array=1-__NJOBS__

# ── Load your modules here if needed ──
# module load cmake gcc gsl boost root

# Framework location and config (the job does not inherit the submit shell)
export FRAMEWORK_ROOT="__FRAMEWORK_ROOT__"
CONFIG="__CONFIG__"
source "${CONFIG}"

# Compute event IDs for this array task
TASK_ID=${SLURM_ARRAY_TASK_ID}
EVENT_START=$(( (TASK_ID - 1) * __EPJ__ + 1 ))
EVENT_END=$(( TASK_ID * __EPJ__ ))
if (( EVENT_END > __NEVENTS__ )); then
    EVENT_END=__NEVENTS__
fi

# Run the chain for each event assigned to this task
for (( eid=EVENT_START; eid<=EVENT_END; eid++ )); do
    echo "=== SLURM array task ${TASK_ID}: running event ${eid} ==="
    __CHAIN_SCRIPT__ "${eid}" "${CONFIG}"
    echo ""
done
JOBEOF

# ── Substitute placeholders ──
sed -i "s|__QUEUE__|${QUEUE}|g"           "${JOB_SCRIPT}"
sed -i "s|__WALLTIME__|${WALLTIME}|g"     "${JOB_SCRIPT}"
sed -i "s|__NCPUS__|${NCPUS}|g"           "${JOB_SCRIPT}"
sed -i "s|__MEM__|${MEM}|g"               "${JOB_SCRIPT}"
sed -i "s|__NJOBS__|${NJOBS}|g"           "${JOB_SCRIPT}"
sed -i "s|__CONFIG__|${CONFIG}|g"         "${JOB_SCRIPT}"
sed -i "s|__EPJ__|${EVENTS_PER_JOB}|g"   "${JOB_SCRIPT}"
sed -i "s|__NEVENTS__|${NEVENTS}|g"       "${JOB_SCRIPT}"
sed -i "s|__CHAIN_SCRIPT__|${CHAIN_SCRIPT}|g" "${JOB_SCRIPT}"
sed -i "s|__FRAMEWORK_ROOT__|${FRAMEWORK_ROOT}|g" "${JOB_SCRIPT}"

echo "Generated SLURM job script: ${JOB_SCRIPT}"
echo "Submitting from ${OUTPUT_BASE} (job logs will be written there)..."
( cd "${OUTPUT_BASE}" && sbatch "${JOB_SCRIPT}" )

else
    echo "ERROR: unknown BATCH_SYSTEM='${BATCH_SYSTEM}'. Use 'pbs' or 'slurm'." >&2
    exit 1
fi

echo "Done.  Monitor with:"
if [[ "${BATCH_SYSTEM}" == "pbs" ]]; then
    echo "  qstat -u \${USER}"
else
    echo "  squeue -u \${USER}"
fi
