#!/bin/bash
# SLURM variant of deisa-dask_launch_script.sh, for machines where MPI
# programs must be launched through srun (e.g. CINES Adastra, where plain
# mpirun is not available).
#
# Run it as a batch job, the script itself being the batch program, from the
# root of the repository (replace <project> below with your Adastra project):
#   sbatch simulations/checkpointing/slurm_deisa-dask_launch_script.sh 1 1
#
# Do NOT run it from `srun --pty bash`: that step holds the GPU of the
# allocation, and the simulation step (`srun --gpus-per-task=1`) then never
# starts (Slurm retries the step creation forever).

#SBATCH --account=<project>
#SBATCH --constraint=MI250
#SBATCH --nodes=1
#SBATCH --ntasks-per-node=1
#SBATCH --cpus-per-task=8
#SBATCH --gpus-per-node=1
#SBATCH --time=00:15:00

SIMU_NODES=${1:-1}
DASK_WORKERS=${2:-1}

PDI_CONFIG=${3:-pdi_deisa.yaml}
ANALYTICS_FILE=${4:-analytics.py}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# sbatch executes a copy of this script from the Slurm spool directory, so
# BASH_SOURCE points there instead of the original file: fall back to the
# directory the job was submitted from (the repository root)
if [ ! -f "$SCRIPT_DIR/activate_deisa_spack_env.sh" ]; then
	SCRIPT_DIR="$SLURM_SUBMIT_DIR/simulations/checkpointing"
fi
if [ ! -f "$SCRIPT_DIR/activate_deisa_spack_env.sh" ]; then
	echo "Cannot find activate_deisa_spack_env.sh: submit the job from the root of the repository" >&2
	exit 1
fi
BASE_DIR="$(cd $SCRIPT_DIR/../.. && pwd)"

. $SCRIPT_DIR/activate_deisa_spack_env.sh

# libfabric is a runtime dependency of the external Cray MPICH, which Spack
# cannot track: make sure the dynamic loader finds it
if [ -d /opt/cray/libfabric/1.20.1/lib64 ]; then
	export LD_LIBRARY_PATH=/opt/cray/libfabric/1.20.1/lib64:${LD_LIBRARY_PATH:-}
fi

SCHEFILE="$BASE_DIR/scheduler.json"
rm -f $SCHEFILE

cd $BASE_DIR

echo "Launch scheduler"
dask scheduler --scheduler-file=$SCHEFILE &
dask_sch_pid=$!

while ! [ -f $SCHEFILE ]; do
	sleep 1
	echo -n .
	# fail fast if the scheduler died: its traceback is printed above
	if ! kill -0 $dask_sch_pid 2>/dev/null; then
		echo
		echo "The dask scheduler failed to start" >&2
		exit 1
	fi
done

# python3 is provided by the Spack environment, jq may not be
export DEISA_DASK_SCHEDULER_ADDRESS=$(python3 -c "import json; print(json.load(open('$SCHEFILE'))['address'])")

echo "Launch workers"
dask worker \
	--nworkers ${DASK_WORKERS} \
	--local-directory /tmp \
	--scheduler-file=${SCHEFILE} &
dask_worker_pid=$!

sleep 10

echo "Launch analytics"
python3 processing/$ANALYTICS_FILE &
analytics_pid=$!

echo "Launch simu"
# --overlap: let the step share the CPUs held by the calling shell (e.g. a
# `srun --pty bash` step); harmless when the script runs under `sbatch`
srun --overlap -n $SIMU_NODES --gpus-per-task=1 --gpu-bind=closest \
	$BASE_DIR/build/simulations/checkpointing/gys_checkpointing \
	$SCRIPT_DIR/params/gys_checkpointing.yaml $SCRIPT_DIR/params/$PDI_CONFIG &
simu_pid=$!

wait ${analytics_pid}
echo "Analytics over"
wait ${simu_pid}
echo "Simulation over"

kill -9 ${dask_worker_pid} ${dask_sch_pid}
