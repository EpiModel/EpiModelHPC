# Function to run an EpiModel sim with the result of an `swfcalib` calibration

The batches are run one after the other in the current R session,
without a subprocess (see
[`EpiModel::netsim_scenarios()`](https://epimodel.github.io/EpiModel/reference/netsim_scenarios.html)
for the same local equivalent). Within a batch, the simulations run in
parallel, one `netsim` call per simulation (see
[`EpiModel::netsim_path_wrapper()`](https://epimodel.github.io/EpiModel/reference/netsim_path_wrapper.html)),
by default with `future::plan("multisession", workers = n_cores)`.
Unlike the `multicore` default of `step_tmpl_netsim_swfcalib_output`,
this also runs in parallel from RStudio and on Windows. Using
`control$future.use.plan <- future::tweak(<your plan>)` will bypass this
setting.

## Usage

``` r
netsim_swfcalib_output(
  path_to_x,
  param,
  init,
  control,
  calib_object,
  n_rep,
  n_cores,
  output_dir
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

- calib_object:

  a formatted calibration object

- n_rep:

  The number of replication to be run for each scenario.

- n_cores:

  The number of CPUs on which the simulations will be run.

- output_dir:

  The folder where the simulation files are to be stored.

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
