# GYSELA I/O Mini App

A minimal application demonstrating GYSELA I/O operations and testing the cpu performance scaling for 5D particle distribution functions.

## Overview

This mini application:

- Initialises a 5D particle distribution function (species × toroidal coordinates × velocity space)
- Writes the distribution function and mesh coordinates to HDF5 files
- Computes fluid moments (density, mean velocity, temperature) via C++ integration or in-situ Python computation
- Measures and saves CPU timing statistics

### Installation

Install Spack, then create the environment providing all the dependencies
(MPI, PDI, DDC, Dask, Deisa...) from the repository root:

```bash
spack env create gysela-io spack.yaml
spack env activate gysela-io && spack install
```

On CINES Adastra, create the environment from `spack-adastra.yaml` instead:
it reuses the system Cray MPICH and the ROCm stack through externals, so they
are not rebuilt from source. To target the MI250X GPUs, edit the kokkos spec
to `kokkos@5.1 +serial +rocm amdgpu_target=gfx90a` before concretizing.

```bash
spack env create gysela-io spack-adastra.yaml
spack env activate gysela-io && spack install
```

Build the mini-app from the activated environment:

```bash
cmake -S . -B build -DCMAKE_TOOLCHAIN_FILE=gyselalibxx/toolchains/cpu.spack.gyselalibxx_env/toolchain.cmake
cmake --build build -j 4 -t gys_checkpointing
```

On Adastra, compile with `hipcc` (required by the ROCm backend of Kokkos) and
link the GPU transport layer of Cray MPICH:

```bash
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_CXX_COMPILER=hipcc \
      -DCMAKE_EXE_LINKER_FLAGS="-L/opt/cray/pe/mpich/8.1.30/gtl/lib -lmpi_gtl_hsa"
cmake --build build -j 4 -t gys_checkpointing
```

On supported HPC platforms, ready-made environments for this mini-app are
provided by the [NumPEx spack-stack](https://github.com/numpex/spack-stack)
(projects `mini-app-io` and `mini-app-insitu`). The launch scripts accept any
Spack installation and environment through the `SPACK_DIR` and
`SPACK_ENV_NAME` variables:

```bash
SPACK_ENV_NAME=mini-app-insitu-v100--v2026-10-16-0 ./simulations/checkpointing/deisa-dask_launch_script.sh 1 1
```

## Usage

### Basic run

```bash
./simulations/checkpointing/deisa-dask_launch_script.sh <nsimu_procs> <nworker_proc> [pdi_config.yml] [analytics_script.py]
```

- `nsimu_procs`: number of MPI ranks for the simulation
- `nworker_proc`: number of Dask workers to use for the analytics
- `pdi_config.yml`: PDI configuration file (default: uses `pdi_deisa.yaml`, in `simulations/checkpointing/params/`)
- `analytics_script.py`: the analytics script to launch from `processing/` (either `analytics.py` if you chose `pdi_deisa.yaml`, or `optimised_analytics.py` if you chose `optimised_pdi_deisa.yaml`)

The launch script activates the `gysela-io` Spack environment located in `~/spack`,
so both must have been created beforehand. Override the Spack location and
environment name with the `SPACK_DIR` and `SPACK_ENV_NAME` environment variables.

### Sequential Run

```bash
source simulations/checkpointing/activate_deisa_spack_env.sh
mpirun -n <nprocs> ./build/simulations/checkpointing/gys_checkpointing simulations/checkpointing/params/gys_checkpointing.yaml simulations/checkpointing/params/seq_pdi.yaml
```

### Run with OAR (Grid'5000)

```bash
./simulations/checkpointing/oar_deisa-dask_launch_script.sh <nsimu_procs> <nworker_proc>
```

### Run with SLURM (e.g. Adastra)

`mpirun` is not allowed there: MPI programs must be launched through `srun`.
Submit the SLURM variant of the launch script as a batch job, from the root of
the repository (replace `<project>` in its `#SBATCH` header with your Adastra
project):

```bash
sbatch simulations/checkpointing/slurm_deisa-dask_launch_script.sh <nsimu_procs> <nworker_proc>
```

The job output lands in `slurm-<jobid>.out`. Do not run the script
interactively from `srun --pty bash`: that step holds the GPU of the
allocation, and the simulation step (`srun --gpus-per-task=1`) never starts.

## Configuration

Edit `simulations/checkpointing/params/gys_checkpointing.yaml` to configure:

- **Mesh**: Grid sizes and ranges for toroidal coordinates (Tor1, Tor2, Tor3) and velocity space (Vpar, Mu)
- **Species**: Number of species, charges, masses
- **Application version**: `"mpi_transpose"` or `"in-situ-diagnostic"` (the latter enables Python-based fluid moments computation)
- **Subfiling**: Switch subfiling on/off at runtime

## Output Files

- **`plasma1.h5`**: Checkpoint file with the distribution function (name configurable via `gysela_io_filename`)
- **`cpu_time.h5`**: CPU timing statistics (initialisation, transpose, GPU↔CPU transfer, I/O)
- **`fdistribu_5D_output.h5`**: Distribution function and mesh coordinates
- **`fluid_moments.h5`**: Fluid moments computed by C++ integration
- **`output/normal_fluid_moments_<iter>.h5`**: Fluid moments computed in-situ via Dask + Deisa
