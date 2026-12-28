#' Email When a Family of Workflows Finishes or Stops
#'
#' @description
#' SLURM's own emails have an empty body and come once per job.
#' `swf_notify()` sets a `slurmworkflow` workflow up to be watched from outside
#' by one small job per *campaign*, a named family of workflows. That job emails
#' when a group of the campaign finishes, and at once when a workflow stops
#' early, saying what finished, what failed and why, and where the rest of the
#' campaign stands.
#'
#' @details
#' Call it after the last step was added. It writes a `notify` folder into the
#' workflow directory, which travels to the HPC with it, and changes nothing
#' else: it adds no step and leaves the `mail-type` options alone. Then start the
#' workflow on the HPC, from the project root, with
#'
#' ```
#' ./workflows/<name>/notify/notify.sh start
#' ```
#'
#' instead of `start_workflow.sh`. `-s` and `-d` work the same way. Starting the
#' workflow with `start_workflow.sh` still works, but it is then not watched.
#'
#' A last step that sends an email cannot do this: a step submits the next one
#' only if it succeeds, so after a failed merge no later step runs.
#'
#' Jobs submitted with `sbatch`, without `slurmworkflow`, can join a campaign
#' with the script's `add` command. See the README next to
#' `hpc_notify_script()`.
#'
#' @section When it emails:
#' * A workflow stopped before its last step: at once. Further stops within an
#'   hour are sent together.
#' * A group has nothing left to run, and all its workflows copied to the HPC
#'   were launched.
#' * Nothing in the campaign is running any more.
#' * All the jobs of a workflow have been held in the queue for half an hour.
#' * Once a day while something is running, only if `daily` is set.
#'
#' Reports, the emails sent, and the log of the job are kept on the HPC in
#' `data/run/.campaigns/<campaign>/`. `notify.sh status <campaign>` prints the
#' current report.
#'
#' @section Mail server:
#' The RSPH compute nodes run no mail service, so the script hands each message
#' to the mail server of the recipient's domain. The default is where Microsoft
#' 365 receives mail for that domain, which is right for `emory.edu`. Set
#' `smtp_host` for other domains.
#'
#' @param wf a `slurmworkflow` workflow summary, with all its steps.
#' @param campaign name of the campaign. Workflows with the same campaign name,
#'   launched from the same project directory, are reported together. Use a new
#'   name for a new round of runs.
#' @param mail_to the address to email.
#' @param label name of this workflow in the emails.
#' @param group the group it belongs to, such as a stage or a scenario set. The
#'   default puts each workflow in its own group, so each one emails when it
#'   finishes.
#' @param title one line describing the campaign, shown in every email.
#' @param planned number of workflows the campaign will have in the end, when
#'   some are launched later.
#' @param daily hour of the day (0 to 23, HPC time) of a daily status email.
#'   `NULL` for none.
#' @param report a shell command run once when the workflow finishes or stops,
#'   from the project root. The first 20 lines it prints are added to the email.
#'   It is stopped after 20 seconds and has no R loaded.
#' @param next_steps what to do once the campaign is over, shown in the last
#'   email.
#' @param mail_from,smtp_host sender address and mail server, if the defaults do
#'   not suit.
#' @param time time limit of the watching job. It hands over to a new one before
#'   the limit. At least one partition of the workflow must allow it.
#'
#' @return `swf_notify()` returns `wf` unchanged. `hpc_notify_script()` returns
#'   the path of the installed script.
#'
#' @examples
#' \dontrun{
#' wf <- make_em_workflow("grid_rural", override = TRUE)
#' # ... add the steps ...
#' swf_notify(
#'   wf,
#'   campaign = "grid",
#'   mail_to = "user@emory.edu",
#'   label = "primary rural",
#'   group = "primary",
#'   title = "Primary vaccine grid, rural and urban"
#' )
#' }
#'
#' @export
swf_notify <- function(wf, campaign, mail_to, label = wf[["name"]],
                       group = label, title = campaign, planned = NULL,
                       daily = NULL, report = NULL, next_steps = NULL,
                       mail_from = NULL, smtp_host = NULL,
                       time = "7-00:00:00") {
  # The summary returned by add_workflow_step() lacks the options set by the
  # step templates (the array size), so read the one on disk.
  wf_disk <- slurmworkflow::load_workflow(wf[["root"]])

  if (!is.character(campaign) || length(campaign) != 1 ||
        !grepl("^[A-Za-z0-9][A-Za-z0-9._-]*$", campaign)) {
    stop("`campaign` must be one name made of letters, digits, '.', '_' or '-'")
  }
  if (!is.character(mail_to) || length(mail_to) != 1 ||
        !grepl("^[^@[:space:]]+@[^@[:space:]]+$", mail_to)) {
    stop("`mail_to` must be one email address")
  }
  if (!is.null(daily) && !(length(daily) == 1 && daily %in% 0:23)) {
    stop("`daily` must be NULL or an hour from 0 to 23")
  }

  conf <- list(
    campaign = campaign,
    title = title,
    mail_to = mail_to,
    mail_from = mail_from,
    smtp_host = smtp_host,
    planned = planned,
    daily = daily,
    partition = wf_disk[["default_sbatch_opts"]][["partition"]],
    time = time,
    next_steps = next_steps,
    label = label,
    group = group,
    n_steps = wf_disk[["n_steps"]],
    arrays = notify_arrays(wf_disk),
    report = report
  )
  # One line per key: the script reads up to the end of the line
  conf <- vapply(conf, function(x) {
    gsub("[\r\n]+", " ", paste(as.character(x), collapse = " "))
  }, "")

  notify_dir <- file.path(wf[["root"]], "notify")
  dir.create(notify_dir, showWarnings = FALSE)
  script <- file.path(notify_dir, "notify.sh")
  file.copy(hpc_notify_script(), script, overwrite = TRUE)
  Sys.chmod(script, "0755")
  # LF endings on Windows too
  con <- file(file.path(notify_dir, "member.conf"), open = "wb")
  on.exit(close(con), add = TRUE)
  writeLines(enc2utf8(paste0(names(conf), "=", conf)), con, useBytes = TRUE)

  message(
    "Campaign \"", campaign, "\": start this workflow on the HPC with\n",
    "    ./", wf[["root"]], "/notify/notify.sh start"
  )
  invisible(wf)
}

#' @rdname swf_notify
#' @export
hpc_notify_script <- function() {
  system.file("hpc_notify", "notify.sh", package = "EpiModelHPC",
              mustWork = TRUE)
}

# Array steps and their number of tasks, as "4:500,6:120". A map step larger
# than `max_array_size` is submitted in slices, so its size comes from its data
# and not from the array option.
#' @noRd
notify_arrays <- function(wf) {
  sizes <- vapply(wf[["steps"]], function(step) {
    array <- step[["sbatch_opts"]][["array"]]
    if (is.null(array)) return(NA_real_)
    map_file <- file.path(wf[["root"]], "SWF", "steps", step[["number"]], "map.rds")
    if (file.exists(map_file)) {
      return(max(lengths(readRDS(map_file)[["dots"]])))
    }
    bounds <- regmatches(array, regexec("^([0-9]+)-([0-9]+)(%[0-9]+)?$", array))[[1]]
    if (length(bounds) == 0) return(NA_real_)
    as.numeric(bounds[3]) - as.numeric(bounds[2]) + 1
  }, 0)
  keep <- !is.na(sizes)
  paste0(which(keep), ":", format(sizes[keep], scientific = FALSE, trim = TRUE),
         collapse = ",", recycle0 = TRUE)
}
