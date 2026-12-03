# EpiModelHPC

## Overview

EpiModelHPC is an R package that extends the core
[EpiModel](https://github.com/EpiModel/EpiModel) package for running
stochastic network epidemic models on high-performance computing (HPC)
systems. It provides step templates for
[slurmworkflow](https://github.com/EpiModel/slurmworkflow), which
handles Slurm-based job scheduling, plus `swfcalib` helpers, cluster
presets and HPC tooling. Scenario batching, merging of simulation output
and restart pools live in EpiModel itself (\>= 2.7.1). Parallelism and
checkpointing come from EpiModel (`ncores`, `.checkpoint.dir` and
`.checkpoint.steps` in `control.net()`).

## Package Structure

- `R/` - 5 source files with core functionality
- `man/` - roxygen2-generated documentation
- `vignettes/` - detailed vignette on slurmworkflow integration
- `tests/` - testthat tests

## Key Dependencies

- **EpiModel** (\>= 2.7.1) - core epidemic modeling framework; provides
  scenario batching, merging and restart pools
- **slurmworkflow** - Slurm workflow management (GitHub:
  EpiModel/slurmworkflow)
- **swfcalib** - calibration framework (GitHub: EpiModel/swfcalib)
- **future** - batch-level parallelization

## Key Functions

- [`step_tmpl_netsim_scenarios()`](http://epimodel.github.io/EpiModelHPC/reference/step_tmpl_netsim_scenarios.md) -
  scenario-based simulation step (HPC); local equivalent
  [`EpiModel::netsim_scenarios()`](https://epimodel.github.io/EpiModel/reference/netsim_scenarios.html)
- [`step_tmpl_merge_netsim_scenarios()`](http://epimodel.github.io/EpiModelHPC/reference/step_tmpl_merge_netsim_scenarios.md)
  /
  [`step_tmpl_merge_netsim_scenarios_tibble()`](http://epimodel.github.io/EpiModelHPC/reference/step_tmpl_merge_netsim_scenarios_tibble.md) -
  merge step; local equivalents
  [`EpiModel::merge_netsim_scenarios()`](https://epimodel.github.io/EpiModel/reference/merge_netsim_scenarios.html)
  /
  [`EpiModel::merge_netsim_scenarios_tibble()`](https://epimodel.github.io/EpiModel/reference/merge_netsim_scenarios_tibble.html)
- [`netsim_swfcalib_output()`](http://epimodel.github.io/EpiModelHPC/reference/netsim_swfcalib_output.md)
  /
  [`step_tmpl_netsim_swfcalib_output()`](http://epimodel.github.io/EpiModelHPC/reference/step_tmpl_netsim_swfcalib_output.md) -
  simulation with `swfcalib` calibration results (local / HPC)
- [`swf_configs_hyak()`](http://epimodel.github.io/EpiModelHPC/reference/swf_configs_hyak.md)
  /
  [`swf_configs_rsph()`](http://epimodel.github.io/EpiModelHPC/reference/swf_configs_rsph.md) -
  cluster presets
  ([`swf_configs_rsph()`](http://epimodel.github.io/EpiModelHPC/reference/swf_configs_rsph.md)
  knows the current RSPH partitions; `preemptable` no longer exists)
- [`step_tmpl_renv_restore()`](http://epimodel.github.io/EpiModelHPC/reference/step_tmpl_renv_restore.md) -
  renv setup on HPC
- [`hpc_doctor_script()`](http://epimodel.github.io/EpiModelHPC/reference/hpc_doctor_script.md),
  [`add_doctor_register_step()`](http://epimodel.github.io/EpiModelHPC/reference/doctor_watch_steps.md),
  [`add_doctor_teardown_step()`](http://epimodel.github.io/EpiModelHPC/reference/doctor_watch_steps.md) -
  workflow monitoring helpers

## Moved to EpiModel (2.10.0)

`netsim_scenarios()`, `merge_netsim_scenarios()`,
`merge_netsim_scenarios_tibble()`, `get_scenarios_batches_infos()`,
`get_scenarios_tibble_infos()`, `make_restart_pool()`,
`validate_restart_pool()` and `netsim_path_wrapper()` now live in
EpiModel (\>= 2.7.1). Do not re-export them: they are called as
`EpiModel::` (or bare, since EpiModelHPC depends on EpiModel).

## Removed in 2.8.0

The pre-`slurmworkflow` HPC path is gone, so do not suggest these
functions: `netsim_hpc()` (use
[`EpiModel::netsim()`](https://epimodel.github.io/EpiModel/reference/netsim.html)
with `ncores` in `control.net()`), `check_cp()`, `initialize_cp()`,
`save_cpdata()` (use EpiModel’s `.checkpoint.dir` and
`.checkpoint.steps`), `savesim()`, `merge_simfiles()`,
`process_simfiles()` (use
[`EpiModel::merge_netsim_scenarios()`](https://epimodel.github.io/EpiModel/reference/merge_netsim_scenarios.html)
or
[`EpiModel::merge_netsim_scenarios_tibble()`](https://epimodel.github.io/EpiModel/reference/merge_netsim_scenarios_tibble.html)),
`sbatch_master()` (use the slurmworkflow step templates), and
`pull_env_vars()` (handled by slurmworkflow). See NEWS.md.

## Build & Check

``` bash
R CMD build .
R CMD check EpiModelHPC_*.tar.gz
```

## Style

- roxygen2 with markdown for documentation
- Pipe operator: `|>` (base R pipe)
- tidyverse style (dplyr, tidyr, rlang)
