# Step template to run EpiModel network simulations with scenarios

This step template is similar to
[`EpiModel::netsim_scenarios()`](https://epimodel.github.io/EpiModel/reference/netsim_scenarios.html)
but for the HPC. It uses
[`slurmworkflow::step_tmpl_map`](https://epimodel.github.io/slurmworkflow/reference/step_tmpl_map.html)
internally and should be used as any `slurmworkflow` step. For details,
see the
[`EpiModel::netsim_scenarios()`](https://epimodel.github.io/EpiModel/reference/netsim_scenarios.html)
documentation. The simulations of a batch are run in parallel, one
`netsim` call per simulation (see
[`EpiModel::netsim_path_wrapper()`](https://epimodel.github.io/EpiModel/reference/netsim_path_wrapper.html)),
by default with `future::plan("multicore", workers = n_cores)`. Using
`control$future.use.plan <- future::tweak(<your plan>)` will bypass this
setting.

## Usage

``` r
step_tmpl_netsim_scenarios(
  path_to_x,
  param,
  init,
  control,
  scenarios_list,
  n_rep,
  n_cores,
  output_dir,
  setup_lines = NULL,
  max_array_size = NULL,
  ...
)
```

## Arguments

- path_to_x:

  Path to a fitted network model or a restart point saved with `saveRDS`
  (See the `x` argument to the
  [`netsim()`](https://epimodel.github.io/EpiModel/reference/netsim.html)
  function), or to a restart pool directory (see
  [`make_restart_pool()`](https://epimodel.github.io/EpiModel/reference/make_restart_pool.html)).

- param:

  Model parameters, as an object of class
  [`param.net`](https://epimodel.github.io/EpiModel/reference/param.net.html).
  Includes transmission probability (`inf.prob`), act rate (`act.rate`),
  recovery rate (`rec.rate`), and demographic rates for models with
  vital dynamics. Custom parameters for extended models may also be
  passed through `param.net`.

- init:

  Initial conditions, as an object of class
  [`init.net`](https://epimodel.github.io/EpiModel/reference/init.net.html).
  Specifies the initial number of infected nodes (`i.num`) and, for SIR
  models, recovered nodes (`r.num`). For two-group models, the
  corresponding `.g2` parameters are also required.

- control:

  Control settings, as an object of class
  [`control.net`](https://epimodel.github.io/EpiModel/reference/control.net.html).
  Key settings include `type` (disease model: `"SI"`, `"SIR"`, or
  `"SIS"`), `nsteps` (number of time steps), `nsims` (number of
  simulations), `tergmLite` (lightweight mode for performance), and
  `resimulate.network` (required for models with vital dynamics). For
  extended models, custom module functions are also passed here.

- scenarios_list:

  A list of scenarios to be run. Produced by the
  [`create_scenario_list()`](https://epimodel.github.io/EpiModel/reference/create_scenario_list.html)
  function

- n_rep:

  The number of replication to be run for each scenario.

- n_cores:

  The number of CPUs on which the simulations will be run.

- output_dir:

  The folder where the simulation files are to be stored.

- setup_lines:

  (optional) a vector of bash lines to be run first. This can be used to
  load the required modules (like R, python, etc).

- max_array_size:

  maximum number of array jobs to be submitted at once. It should be
  strictly less than the maximum number of jobs you are allowed to
  submit to `slurm` on your HPC. If the number of jobs is greater than
  `max_array_size`, they will be submitted in multiple batches. The
  submission of the next batch is automatically handled by
  `slurmworkflow`.

- ...:

  arguments to vectorize over (vectors or lists of strictly positive
  length, or all of zero length). See also ‘Details’.

## Value

a template function to be used by `add_workflow_step`

## Checkpointing

This function takes care of editing `.checkpoint.dir` to create unique
sub directories for each scenario, batch and simulation:
"\<.checkpoint.dir\>/sim\_\_\_\_\<batch_num\>/sim\_". The `control.net`
way of setting up checkpoints can be used transparently. Unless
`.checkpoint.keep` is `TRUE`, the batch directory is removed once the
batch file is saved.

## Step Template

Step Templates are helper functions to be used within
`add_workflow_step`. Some basic ones are provided by the `slurmworkflow`
package. They instruct the workflow to run either a bash script, a set
of bash lines given as a character vector or an R script. Additional
Step Templates can be created to simplify specific tasks. The easiest
way to do so is as wrappers around existing templates.
