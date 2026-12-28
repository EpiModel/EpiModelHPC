# Campaign emails

SLURM's own emails have an empty body and come once per job. `notify.sh` sends a few emails that say something: what finished, what failed and why, and where the rest of the campaign stands.

A *campaign* is a named family of workflows or `sbatch` jobs. One small job per campaign (1 core, `notify_<project>_<campaign>`) looks at the queue every 5 minutes from outside, so it also reports a workflow that broke before its last step. It only reads the queue, the logs and the result files. It never cancels, holds or requeues a job.

## slurmworkflow workflows

Build with `EpiModelHPC::swf_notify()` as the last call, copy the workflow to the HPC as usual, and start it from the project root with

```
./workflows/<name>/notify/notify.sh start        # -s and -d as for start_workflow.sh
```

After a failure, `start -s <step>` restarts the workflow and keeps watching it. See `?swf_notify`.

## Raw sbatch jobs

Copy the script to the HPC once (`EpiModelHPC::hpc_notify_script()` gives its path) and register each run after submitting it, from the directory it was submitted from:

```
notify.sh add <campaign> --label MS --group arm1 --jobs fit_arm1_MS,post_arm1_MS \
  --ok-log logs/arm1_MS_post.out --ok-re '^Validation \(status 0\)' \
  --mail-to user@emory.edu --partition epimodel,week-long-cpu
```

| Option | |
|---|---|
| `--label`, `--group` | names in the emails; a group emails when it finishes (default: the label) |
| `--jobs` | exact job names, or job ids; a run is over when none is in the queue |
| `--ok-log`, `--ok-re` | it succeeded if the last line of this log matches this extended regular expression |
| `--ok-file` | or: it succeeded if this file was written |
| `--log` | another log to quote when it fails |
| `--attach` | the jobs were submitted before being registered, so older results count; a group that had already finished is shown but not announced |
| `--report` | command whose output is added to the email |
| `--mail-to`, `--partition` | needed the first time; the partition must allow `--time` (default 7 days) |
| `--title`, `--planned`, `--daily`, `--next`, `--mail-from`, `--smtp-host` | as in `?swf_notify` |

A job resubmitted by hand under the same name is picked up while the campaign is running. Once the notifier has exited, `add` it again.

## Looking at a campaign

```
./data/run/.campaigns/<campaign>/notify.sh status <campaign>   # print the report
```

That folder also holds the emails sent (`mail/`) and the log of the job (`notifier.log`). To check that mail gets through, run `notify.sh test <campaign>` in a job on a compute node.

To stop the emails of a campaign, cancel its `notify_*` jobs. To start over under the same name, delete its folder.

## Limits

- slurmworkflow 0.1 only. `start` refuses a 0.2 workflow.
- RSPH keeps no job accounting, so causes come from the logs. A task killed without a trace shows up as "did not finish".
- The first notifier job waits in the queue like any other. A run that fails before it starts is reported when it does.
- Task counts need the log lines written by slurmworkflow's R steps. For bash array steps only killed tasks are counted.
