# Changelog

## EpiModelHPC 2.10.1

### BUG FIXES

- The deploy doctor’s `MAIL_TO` email is sent straight to the
  recipient’s mail server. It relied on the `mail` command, which some
  compute nodes lack, and was then lost without a trace; a failed send
  now shows in the log.

## EpiModelHPC 2.10.0

### BREAKING CHANGES

- The scenario and restart pool functions moved to EpiModel (\>= 2.7.1):
  [`netsim_scenarios()`](https://epimodel.github.io/EpiModel/reference/netsim_scenarios.html),
  [`merge_netsim_scenarios()`](https://epimodel.github.io/EpiModel/reference/merge_netsim_scenarios.html),
  [`merge_netsim_scenarios_tibble()`](https://epimodel.github.io/EpiModel/reference/merge_netsim_scenarios_tibble.html),
  [`get_scenarios_batches_infos()`](https://epimodel.github.io/EpiModel/reference/get_scenarios_batches_infos.html)
  and
  [`get_scenarios_tibble_infos()`](https://epimodel.github.io/EpiModel/reference/get_scenarios_tibble_infos.html),
  together with the restart pool functions introduced in this release,
  [`make_restart_pool()`](https://epimodel.github.io/EpiModel/reference/make_restart_pool.html),
  [`validate_restart_pool()`](https://epimodel.github.io/EpiModel/reference/validate_restart_pool.html)
  and
  [`netsim_path_wrapper()`](https://epimodel.github.io/EpiModel/reference/netsim_path_wrapper.html).
  EpiModelHPC keeps the `slurmworkflow` step templates, the `swfcalib`
  helpers, the cluster presets and the HPC doctor. Code calling
  [`EpiModelHPC::netsim_scenarios()`](https://epimodel.github.io/EpiModel/reference/netsim_scenarios.html)
  and friends must use `EpiModel::` (or the bare names, since
  EpiModelHPC depends on EpiModel): there are no re-exports.
- The internal batch helpers that projects call with `EpiModelHPC:::` in
  their own step templates moved to EpiModel too, under new names:
  `netsim_scenarios_setup()` is now
  [`EpiModel::.scenarios_setup()`](https://epimodel.github.io/EpiModel/reference/dot-scenarios_setup.html),
  `netsim_run_one_scenario()` is now
  [`EpiModel::.run_batch()`](https://epimodel.github.io/EpiModel/reference/dot-run_batch.html)
  and `get_batch_plan()` is now
  [`EpiModel::.batch_plan()`](https://epimodel.github.io/EpiModel/reference/dot-batch_plan.html).
  They take the same arguments except `libraries` (removed, see below):
  passing it gives an “unused argument” error, and the `MoreArgs`
  returned by
  [`.scenarios_setup()`](https://epimodel.github.io/EpiModel/reference/dot-scenarios_setup.html)
  no longer has a `libraries` element (it held `slurmworkflow` and
  `EpiModelHPC`). Pass the arguments by name: `libraries` sat between
  `control` and `output_dir` in `netsim_run_one_scenario()`, so an old
  positional call to
  [`.run_batch()`](https://epimodel.github.io/EpiModel/reference/dot-run_batch.html)
  shifts every argument after `control`.
- Requires EpiModel 2.7.1: restart points holding a single simulation
  (`make_restart_point(sim_num = )`), the `keep.run`,
  `keep.cumulative.edgelist` and `keep.attr.history` arguments of
  `merge.netsim()`, merges of batches in sequence, and the scenario and
  restart pool functions above. Until EpiModel 2.7.1 is on CRAN, it is
  installed from GitHub (`github::EpiModel/EpiModel` in `Remotes`).
- Each simulation of a batch is now its own
  [`netsim()`](https://epimodel.github.io/EpiModel/reference/netsim.html)
  call (one per `future` worker), as in
  [`EpiModel::netsim_path_wrapper()`](https://epimodel.github.io/EpiModel/reference/netsim_path_wrapper.html),
  which every batch of
  [`EpiModel::netsim_scenarios()`](https://epimodel.github.io/EpiModel/reference/netsim_scenarios.html)
  and
  [`step_tmpl_netsim_scenarios()`](http://epimodel.github.io/EpiModelHPC/reference/step_tmpl_netsim_scenarios.md)
  runs. Restarting from a single file holding several simulations
  (e.g. a merged restart object) restarts every simulation from the
  first one; make a pool with
  [`EpiModel::make_restart_pool()`](https://epimodel.github.io/EpiModel/reference/make_restart_pool.html)
  instead. Runs from a fitted network model read it once per simulation.
- The scenario runners reject `control$raw.output = TRUE` at setup. This
  includes
  [`EpiModel::netsim_scenarios()`](https://epimodel.github.io/EpiModel/reference/netsim_scenarios.html),
  [`step_tmpl_netsim_scenarios()`](http://epimodel.github.io/EpiModelHPC/reference/step_tmpl_netsim_scenarios.md)
  and the `swfcalib` output runners, which set their batches up with
  [`EpiModel::.scenarios_setup()`](https://epimodel.github.io/EpiModel/reference/dot-scenarios_setup.html).
- With checkpointing, each simulation checkpoints in
  `<.checkpoint.dir>/sim__<scenario>__<batch>/sim_<k>`.
- [`step_tmpl_netsim_swfcalib_output()`](http://epimodel.github.io/EpiModelHPC/reference/step_tmpl_netsim_swfcalib_output.md)
  now runs its batches with
  `future::plan("multicore", workers = n_cores)` by default, like
  [`step_tmpl_netsim_scenarios()`](http://epimodel.github.io/EpiModelHPC/reference/step_tmpl_netsim_scenarios.md).
  It previously used the `multisession` default of
  [`EpiModel::netsim()`](https://epimodel.github.io/EpiModel/reference/netsim.html),
  whose PSOCK workers can stall at startup and outlive a cancelled job
  on the HPC. `control$future.use.plan <- future::tweak(<your plan>)`
  still overrides the default.
- [`netsim_scenarios()`](https://epimodel.github.io/EpiModel/reference/netsim_scenarios.html)
  no longer runs each batch in a `callr` subprocess:
  [`EpiModel::netsim_scenarios()`](https://epimodel.github.io/EpiModel/reference/netsim_scenarios.html)
  runs its batches one after the other in the current R session, and the
  `future` plan is set in the calling session.
  [`step_tmpl_netsim_scenarios()`](http://epimodel.github.io/EpiModelHPC/reference/step_tmpl_netsim_scenarios.md)
  is unaffected, since each batch already ran in its own Slurm task.
- [`netsim_swfcalib_output()`](http://epimodel.github.io/EpiModelHPC/reference/netsim_swfcalib_output.md)
  runs its batches one after the other in the current R session instead
  of in a `callr` subprocess, like
  [`EpiModel::netsim_scenarios()`](https://epimodel.github.io/EpiModel/reference/netsim_scenarios.html).
  The `future` plan is now set in the calling session.
- The `libraries` argument is removed from
  [`step_tmpl_netsim_scenarios()`](http://epimodel.github.io/EpiModelHPC/reference/step_tmpl_netsim_scenarios.md),
  [`netsim_swfcalib_output()`](http://epimodel.github.io/EpiModelHPC/reference/netsim_swfcalib_output.md)
  and
  [`step_tmpl_netsim_swfcalib_output()`](http://epimodel.github.io/EpiModelHPC/reference/step_tmpl_netsim_swfcalib_output.md),
  as from
  [`EpiModel::netsim_scenarios()`](https://epimodel.github.io/EpiModel/reference/netsim_scenarios.html).
  It never worked as intended: it attached the packages in the session
  running the batches, which reached the simulations only through
  `multicore` forks, never `multisession` workers. Module code written
  in a script must call package functions with `pkg::`; modules from a
  package find the functions it imports.
  [`step_tmpl_netsim_scenarios()`](http://epimodel.github.io/EpiModelHPC/reference/step_tmpl_netsim_scenarios.md)
  warns when given `libraries`, and the two `swfcalib` runners give an
  “unused argument” error.
- Imports drops `callr`, `fs`, `stringr`, `tidyselect` and
  `future.apply`, unused once the functions above moved. `fs` moves to
  Suggests, for the vignette code.

### NEW FEATURES

- Restart pools, now in `EpiModel`: a directory of single simulation
  restart points (`1.rds`, `2.rds`, …) with a `pool_index.csv` can be
  passed as `path_to_x` to
  [`EpiModel::netsim_scenarios()`](https://epimodel.github.io/EpiModel/reference/netsim_scenarios.html),
  [`step_tmpl_netsim_scenarios()`](http://epimodel.github.io/EpiModelHPC/reference/step_tmpl_netsim_scenarios.md),
  [`netsim_swfcalib_output()`](http://epimodel.github.io/EpiModelHPC/reference/netsim_swfcalib_output.md)
  and
  [`step_tmpl_netsim_swfcalib_output()`](http://epimodel.github.io/EpiModelHPC/reference/step_tmpl_netsim_swfcalib_output.md).
  Simulation `k` of a scenario (numbered over all its batches) starts
  from pool element `(k - 1) %% N + 1`, the same for every scenario, so
  scenarios can be compared simulation by simulation.
- [`EpiModel::make_restart_pool()`](https://epimodel.github.io/EpiModel/reference/make_restart_pool.html)
  makes such a pool from the batch files of a previous run, with
  [`EpiModel::make_restart_point()`](https://epimodel.github.io/EpiModel/reference/make_restart_point.html).
  Pool element `i` is made from row `i` of `keep_sims`, and a
  `pool_index.csv` file records the batch, simulation and EpiModel
  version of each element.
- [`EpiModel::validate_restart_pool()`](https://epimodel.github.io/EpiModel/reference/validate_restart_pool.html)
  checks a pool before use: a file for each element of `pool_index.csv`,
  each a single simulation restart point made with the installed
  EpiModel major.minor version, all with the same number of time steps.
  It returns a table of the elements (number of simulations, number of
  time steps kept).
- [`EpiModel::netsim_path_wrapper()`](https://epimodel.github.io/EpiModel/reference/netsim_path_wrapper.html)
  runs one
  [`netsim()`](https://epimodel.github.io/EpiModel/reference/netsim.html)
  call per simulation, from a pool or from a single file, and is what
  every batch of
  [`EpiModel::netsim_scenarios()`](https://epimodel.github.io/EpiModel/reference/netsim_scenarios.html),
  [`step_tmpl_netsim_scenarios()`](http://epimodel.github.io/EpiModelHPC/reference/step_tmpl_netsim_scenarios.md)
  and the `swfcalib` output runners runs. Batches are then merged with
  [`merge()`](https://rdrr.io/r/base/merge.html). Before running from a
  pool, it checks from `pool_index.csv` that the elements it uses were
  made with the installed EpiModel major.minor version.
- [`EpiModel::merge_netsim_scenarios()`](https://epimodel.github.io/EpiModel/reference/merge_netsim_scenarios.html)
  and
  [`step_tmpl_merge_netsim_scenarios()`](http://epimodel.github.io/EpiModelHPC/reference/step_tmpl_merge_netsim_scenarios.md)
  gain the `keep.run`, `keep.cumulative.edgelist` and
  `keep.attr.history` arguments of `merge.netsim()`.

### BUG FIXES

- [`EpiModel::get_scenarios_batches_infos()`](https://epimodel.github.io/EpiModel/reference/get_scenarios_batches_infos.html)
  sorts the batch files by scenario, then batch number. They were listed
  in alphabetical order of their file names (batch `10` before batch
  `2`), so
  [`EpiModel::merge_netsim_scenarios()`](https://epimodel.github.io/EpiModel/reference/merge_netsim_scenarios.html)
  merged the batches of a scenario with 10 or more batches out of order,
  and simulation `k` of the merged object was not simulation `k` of the
  scenario.
  [`step_tmpl_merge_netsim_scenarios()`](http://epimodel.github.io/EpiModelHPC/reference/step_tmpl_merge_netsim_scenarios.md)
  and
  [`step_tmpl_merge_netsim_scenarios_tibble()`](http://epimodel.github.io/EpiModelHPC/reference/step_tmpl_merge_netsim_scenarios_tibble.md)
  call the fixed function.
- [`step_tmpl_merge_netsim_scenarios()`](http://epimodel.github.io/EpiModelHPC/reference/step_tmpl_merge_netsim_scenarios.md)
  passed `keep.diss.stats` and `param.error` in swapped order to its
  inner function, and swapped them back when calling
  [`EpiModel::merge_netsim_scenarios()`](https://epimodel.github.io/EpiModel/reference/merge_netsim_scenarios.html).
  Arguments are now passed by name.

## EpiModelHPC 2.9.3

### BREAKING CHANGES

- [`swf_configs_rsph()`](http://epimodel.github.io/EpiModelHPC/reference/swf_configs_rsph.md)
  targets the current RSPH partitions. `partition` defaults to
  `"epimodel"`, the lab’s dedicated nodes, instead of `"preemptable"`,
  which no longer exists on the cluster and now gives an error saying
  so. It accepts `epimodel`, `CIDMATH`, `short-cpu`, `day-long-cpu`,
  `week-long-cpu`, `month-long-cpu`, `interactive-cpu` and `largemem`,
  as a vector or a comma-separated string, so a step can start on
  whichever listed partition has room first.
- [`swf_configs_rsph()`](http://epimodel.github.io/EpiModelHPC/reference/swf_configs_rsph.md)
  defaults `r_version` to 4.6.1, the current spack build. Projects whose
  lockfile records R 4.5 pass `r_version = "4.5.1"`.

### NEW FEATURES

- [`swf_configs_rsph()`](http://epimodel.github.io/EpiModelHPC/reference/swf_configs_rsph.md)
  returns `max_cores`, the largest `cpus-per-task` a single task can
  request on every listed partition: 32, or 16 when `interactive-cpu` is
  listed and 31 when `largemem` is.
- [`swf_configs_rsph()`](http://epimodel.github.io/EpiModelHPC/reference/swf_configs_rsph.md)
  warns when `r_version` is not a full version. `spack load r@4.3` fails
  because it matches three builds.
- [`?swf_configs_rsph`](http://epimodel.github.io/EpiModelHPC/reference/swf_configs_rsph.md)
  documents the time and core limits of each partition, the 5 GB per CPU
  memory default, and the array size ceiling.

### OTHER

- The restore step from
  [`swf_configs_rsph()`](http://epimodel.github.io/EpiModelHPC/reference/swf_configs_rsph.md)
  gets 180 minutes instead of 120, as in the EpiModelHIV-Template. A
  first restore under a new R version builds every package from source.
- The `epimodelhiv-slurmworkflow` vignette is rewritten for the current
  EpiModelHIV-Template: `make_em_workflow()` in `R/hpc_configs.R`,
  `renv.lock.hpc` restored on compute nodes by the first step,
  `data/run/`, the current partitions and `max_array_size = 1000`. It no
  longer passes `save_pattern` (removed in 2.5.0) or reserves whole
  nodes for simulation steps, and it points to the Template chapter
  READMEs and the wiki for the step-by-step instructions.

## EpiModelHPC 2.9.2

### NEW FEATURES

- `degen_watch.sh` announces a task that exhausts `MAX_RESTARTS` instead
  of retiring it quietly. The cap is a terminal state: the task is
  confirmed pathological, the doctor stops intervening, and the task
  then holds its slot until walltime producing nothing. It previously
  said so with one lowercase `restarts exhausted; leaving it` in the
  middle of a verbose sweep, which is the same shape of silent ending as
  a TIME_LIMIT kill mailed to nobody. The line is now a `!! EXHAUSTED`
  token carrying the task, classification, node and restart count; the
  sweep summary gains an `exhausted=` counter; and setting `MAIL_TO`
  sends one message per newly exhausted task. Alerts are emitted once
  per task rather than once per sweep, deduplicated through the
  campaign-scoped ledger already in `STATE_FILE`, since the doctor
  re-probes every ten minutes and an exhausted task stays exhausted.

  Observed on a `swfcalib` campaign that ran the pre-2.8.3 classifier:
  task `41767827_48` wedged in PSOCK worker startup three times, getting
  3, 3 and 1 of its 8 workers through package loading before each
  requeue, and took about 4.5 hours to deliver one 95-minute batch.
  Nothing surfaced that except reading the sweep log by hand.

## EpiModelHPC 2.9.1

### BUG FIXES

- `degen_watch.sh` no longer judges the job it is running inside. The
  doctor’s own job name necessarily matches `PATTERN`, since that is how
  it is scoped to a campaign, so it sits inside its own task set; and
  once the process scan widened past `pgrep -x R` in 2.9.0, its own
  `sleep` and `ssh` processes became visible too. That reads as a task
  at 0% CPU with nothing in D-state, which is exactly the `hung`
  signature, so the doctor confirmed itself hung once per sweep and
  would have requeued itself. Caught on the first campaign to run 2.9.0:
  ten consecutive confirmations of the doctor’s own job id, spared only
  because its restart counter already sat at `MAX_RESTARTS`. Any task
  whose `jobid` equals `SLURM_JOB_ID` is now skipped before
  classification.

## EpiModelHPC 2.9.0

### NEW FEATURES

- The doctor no longer assumes a task’s work happens in R. Task
  membership is decided by `SLURM_JOB_ID` from `/proc/<pid>/environ`
  rather than by process name, so a compiled child such as an
  `rstan`/`cmdstanr` `model_<hash>` binary is attributed to the task
  that launched it. `pgrep -x R` saw only the idle R wrapper and
  reported `nproc=1 med_cpu=0` for a task consuming four cores. The
  batch script wrapper is excluded by name so `nproc` still reflects the
  workload and a starting task keeps its `MIN_PROC` grace period.
- `probe_node_cpu.sh` reports `top_cpu=`, the busiest single process in
  a task, and `degen_watch.sh` declines to judge any task whose
  `top_cpu` exceeds `MULTICORE_CPU` (default 150), reporting it as
  `threaded`. The whole detector rests on one simulation per core at
  about 100%, which is what makes a median a starvation signal; a
  threaded binary at several hundred percent is outside that model, and
  a healthy 4-thread chain cannot be told from a contended 8-thread one
  from outside the process. Under-flagging is the correct failure, since
  the alternative is requeuing a healthy Bayesian fit.
- `probe_node_cpu.sh` reports `nodeinfo=1 cores= load1=` per node,
  printed for any node that produced a suspect. The probe only sees the
  invoking user’s processes, so another account’s job can starve a task
  with nothing in the per-task view to show for it. Load against core
  count separates a suspect on a node at 30 of 32, where contention is
  real and excluding the node may be justified, from the same suspect on
  a node at 4 of 32, where it is not.

### BUG FIXES

- `degen_watch.sh` warns when the probe reached its nodes but attributed
  no process to any running task. The existing guard only covered a
  probe that returned nothing at all, which the new per-node line makes
  impossible.
- `probe_node_cpu.sh` no longer leaks “Permission denied” to stderr when
  scanning processes it cannot read. `2>/dev/null` after an input
  redirect is set up only after the failing open, so it never caught the
  shell’s own message; it now precedes the redirect. Only reachable
  since the scan widened beyond the user’s own R processes.

## EpiModelHPC 2.8.3

### BUG FIXES

- `degen_watch.sh` no longer reports an idle task as CPU-starved, and no
  longer excludes the node it was running on. `dstate == 0` defaulted to
  `cpustarv` at any CPU level, but losing a share of the cores to a
  competitor reads near 50% and a task with no competitor and no I/O
  wait reads near zero. On a 64-task `swfcalib` array, 100 of 127
  confirmed events read 0-3% against 23 at the genuine 51% signature;
  the nodes blamed were idle and process-free minutes later, and the
  requeued tasks had never begun work, all stopping inside package
  loading. `dstate == 0` with CPU at or below `HUNG_CPU` is now
  classified `hung`: still requeued promptly, but the node is not
  implicated, matching what the classifier already did for the same
  condition when one process happened to be in D-state.
- The confirmation line reports the classification (`CONFIRMED HUNG`,
  `CONFIRMED CPU-STARVED`, `CONFIRMED IO-STALLED`) instead of a blanket
  `CONFIRMED STARVED`. The label is what sends an operator looking for a
  competitor that may never have been there. The `CONFIRMED` token is
  unchanged, so existing log greps still match.

## EpiModelHPC 2.8.2

### OTHER

- [`make_calibrated_scenario()`](http://epimodel.github.io/EpiModelHPC/reference/make_calibrated_scenario.md)
  calls
  [`swfcalib::load_calib_object()`](https://epimodel.github.io/swfcalib/reference/load_calib_object.html)
  and
  [`swfcalib::get_default_proposal()`](https://epimodel.github.io/swfcalib/reference/get_default_proposal.html)
  with `::` now that both are exported (EpiModel/swfcalib#34), clearing
  the `:::` NOTE from `R CMD check`. Requires a swfcalib built from
  `main` at or after that merge; the version there is unchanged at
  0.0.0.9000, so `DESCRIPTION` cannot state the requirement.

## EpiModelHPC 2.8.1

### BUG FIXES

- `deploy_doctor.sh` locates its sibling scripts correctly when a
  project wrapper submits itself and then runs the installed doctor by
  full path. 2.6.3 made `scontrol show job` outrank `$BASH_SOURCE`,
  which is right for `sbatch deploy_doctor.sh` but wrong here:
  `scontrol` reports the wrapper, not the doctor. The startup guard
  caught it, so the job failed loudly rather than sweeping nothing, but
  it failed. Each candidate is now tested for the siblings instead of
  being ranked blind, so both launch styles work with no `ROOT` set.

## EpiModelHPC 2.8.0

### BREAKING CHANGES

- Removed the pre-`slurmworkflow` HPC path. It was driven by environment
  variables exported from a hand-written master sbatch script, and
  nothing in the package or in any current project still reached it.
  Replacements:
  - `netsim_hpc()`: use
    [`EpiModel::netsim()`](https://epimodel.github.io/EpiModel/reference/netsim.html)
    directly, with `ncores` in
    [`control.net()`](https://epimodel.github.io/EpiModel/reference/control.net.html)
    for parallelism.
  - `check_cp()`, `initialize_cp()`, `save_cpdata()`: use EpiModel’s
    `.checkpoint.dir` and `.checkpoint.steps` in
    [`control.net()`](https://epimodel.github.io/EpiModel/reference/control.net.html).
  - `savesim()`, `merge_simfiles()`, `process_simfiles()`: use
    [`merge_netsim_scenarios()`](https://epimodel.github.io/EpiModel/reference/merge_netsim_scenarios.html)
    or
    [`merge_netsim_scenarios_tibble()`](https://epimodel.github.io/EpiModel/reference/merge_netsim_scenarios_tibble.html).
  - `sbatch_master()`: use the `slurmworkflow` step templates,
    [`step_tmpl_netsim_scenarios()`](http://epimodel.github.io/EpiModelHPC/reference/step_tmpl_netsim_scenarios.md)
    and friends.
  - `pull_env_vars()`: handled internally by `slurmworkflow`.
  - `verbose.hpc.net()`: no replacement. It printed progress for
    `netsim_hpc()` only.
- Dropped dependencies, all unused once the above went: `doParallel`,
  `foreach`, `ergm`, `tergm`, `tidyr`, and `network` from Suggests.

### OTHER

- `CLAUDE.md` and `_pkgdown.yml` are excluded from the built package.
- Removed `test-netsimpar.R`, which exercised
  [`EpiModel::netsim()`](https://epimodel.github.io/EpiModel/reference/netsim.html)
  rather than anything in this package.
- Refreshed stale metadata: the `Description` field no longer advertises
  PBS check-pointing, the package documentation no longer carries a
  hand-maintained version table, and three dead URLs are fixed.

## EpiModelHPC 2.7.0

### NEW FEATURES

- The deploy doctor reports pending-side barriers. `slurmworkflow`
  submits netsim in slices and the next slice only goes in when the last
  task of the current one finishes, so one queued straggler stops all
  progress. There is no process to probe, so the CPU detector was blind
  to it. Sweeps with tasks pending and none running are now counted and,
  past `BARRIER_WARN`, reported with each pending task’s SLURM reason.
  Observability only; slice progression is untouched.

- The deploy doctor exits promptly when a campaign really is finished.
  It reads the same watch list
  [`add_doctor_teardown_step()`](http://epimodel.github.io/EpiModelHPC/reference/doctor_watch_steps.md)
  maintains, passed as `WATCH_DIR`. With a campaign still registered an
  empty queue is treated as a lull between steps and it waits the full
  `IDLE_EXIT`; with none registered it exits after the shorter
  `IDLE_FAST`. The watch list can only make it more patient, so a stale
  marker cannot hold it open to its walltime.

### BUG FIXES

- Task counting uses `squeue -r`, so a collapsed pending array range
  contributes the tasks it actually holds rather than one. Reported
  counts read higher than before for the same queue.

## EpiModelHPC 2.6.4

### BREAKING CHANGES

- [`swf_configs_rsph()`](http://epimodel.github.io/EpiModelHPC/reference/swf_configs_rsph.md)
  no longer takes `git_version` and no longer loads git. Git is the
  system binary on the RSPH compute nodes, verified against the cluster.
  [`swf_configs_hyak()`](http://epimodel.github.io/EpiModelHPC/reference/swf_configs_hyak.md)
  is unchanged.

### OTHER

- [`swf_configs_rsph()`](http://epimodel.github.io/EpiModelHPC/reference/swf_configs_rsph.md)
  defaults `r_version` to 4.5.1, up from 4.2.1.

## EpiModelHPC 2.6.0

### NEW FEATURES

- [`swf_cleanup_r_workers()`](http://epimodel.github.io/EpiModelHPC/reference/swf_cleanup_r_workers.md)
  returns bash lines trapping `TERM` and `EXIT` to reap a job’s own R
  workers. RSPH runs `proctrack/linuxproc` with no cgroup containment,
  so PSOCK workers reparent to init and survive `scancel`, staying
  pinned to cores SLURM has already re-allocated. One cancelled
  calibration array left 163 orphans on 15 nodes for about 2.5 hours.
  [`swf_configs_rsph()`](http://epimodel.github.io/EpiModelHPC/reference/swf_configs_rsph.md)
  appends the trap to `r_loader` by default; set
  `cleanup_workers = FALSE` to opt out.

- [`hpc_doctor_script()`](http://epimodel.github.io/EpiModelHPC/reference/hpc_doctor_script.md)
  locates four bundled shell tools that detect and recover degenerate
  SLURM tasks by measuring CPU utilisation rather than elapsed runtime.
  See `inst/hpc_doctor/README.md`.

- [`add_doctor_register_step()`](http://epimodel.github.io/EpiModelHPC/reference/doctor_watch_steps.md)
  and
  [`add_doctor_teardown_step()`](http://epimodel.github.io/EpiModelHPC/reference/doctor_watch_steps.md)
  maintain a watch list so a deploy doctor shared across concurrent
  campaigns is stopped only when the last one finishes.
