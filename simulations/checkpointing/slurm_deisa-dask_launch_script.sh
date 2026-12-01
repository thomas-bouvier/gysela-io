#!/bin/bash
# SLURM variant of deisa-dask_launch_script.sh, for machines where MPI
# programs must be launched through srun (e.g. CINES Adastra, where plain
# mpirun is not available).
#
# The script must run ON an allocated compute node, either interactively:
#   salloc --account=<project> --constraint=MI250 --nodes=1 \
#          --ntasks-per-node=1 --cpus-per-task=8 --gpus-per-node=1 \
#          --time=02:00:00
#   srun --pty bash
#   ./simulations/checkpointing/slurm_deisa-dask_launch_script.sh 1 1
#
# ... or as a batch job, where the script itself is the batch program:
#   sbatch --account=<project> --constraint=MI250 --nodes=1 \
#          --ntasks-per-node=1 --cpus-per-task=8 --gpus-per-node=1 \
#          --time=02:00:00 \
#          simulations/checkpointing/slurm_deisa-dask_launch_script.sh 1 1

SIMU_NODES=${1:-1}
DASK_WORKERS=${2:-1}

PDI_CONFIG=${3:-pdi_deisa.yaml}
ANALYTICS_FILE=${4:-analytics.py}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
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
