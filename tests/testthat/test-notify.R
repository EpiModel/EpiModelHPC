# The campaign notifier is a bash script. These tests run it one look at a time
# ("tick") against a fake squeue, sbatch and curl, with a clock set by the test.

skip_on_os("windows")
skip_if(Sys.which("bash") == "", "bash not available")

t0 <- 1798340000 # December 26, 2026

local_cluster <- function(env = parent.frame()) {
  dir <- normalizePath(withr_tempdir(env))
  bin <- file.path(dir, "bin")
  dir.create(bin)
  fake <- function(name, lines) {
    path <- file.path(bin, name)
    writeLines(c("#!/bin/bash", lines), path)
    Sys.chmod(path, "0755")
  }
  # queue: lines of id|state|name|reason|workdir|command
  fake("squeue", c(
    paste0("Q='", dir, "/queue'"),
    paste0("[ ! -f '", dir, "/squeue_fails' ] || exit 1"),
    "name=''; fmt=''",
    "while [ $# -gt 0 ]; do case $1 in -n) name=$2; shift;; -o) fmt=$2; shift;; esac; shift; done",
    "[ -f \"$Q\" ] || exit 0",
    "case $fmt in",
    "  %i) awk -F'|' -v n=\"$name\" '$3 == n && $2 == \"PENDING\" { print $1 }' \"$Q\" ;;",
    "  %o) cut -d'|' -f6 \"$Q\" ;;",
    "  *) cat \"$Q\" ;;",
    "esac"
  ))
  fake("sbatch", c(
    paste0("echo \"$@\" >> '", dir, "/sbatch_calls'"),
    "echo 900"
  ))
  fake("curl", c(
    paste0("[ ! -f '", dir, "/curl_fails' ] || exit 7"),
    paste0("echo \"$@\" >> '", dir, "/curl_calls'")
  ))
  proj <- file.path(dir, "proj")
  dir.create(proj)
  list(dir = dir, bin = bin, proj = normalizePath(proj))
}

withr_tempdir <- function(env) {
  path <- tempfile("notify")
  dir.create(path)
  do.call("on.exit", list(bquote(unlink(.(path), recursive = TRUE)), add = TRUE),
          envir = env)
  path
}

notify <- function(cl, ..., now = t0, script = hpc_notify_script(), job = "") {
  old <- setwd(cl$proj)
  on.exit(setwd(old))
  out <- suppressWarnings(system2(
    "bash", c(shQuote(script), vapply(c(...), shQuote, "")),
    stdout = TRUE, stderr = TRUE,
    env = c(
      paste0("PATH=", cl$bin, ":", Sys.getenv("PATH")),
      paste0("NOTIFY_NOW=", now), "USER=me", paste0("SLURM_JOB_ID=", job)
    )
  ))
  list(out = out, status = attr(out, "status") %||% 0L)
}
`%||%` <- function(x, y) if (is.null(x)) y else x

queue <- function(cl, ...) writeLines(as.character(c(...)), file.path(cl$dir, "queue"))
swf_job <- function(root, id, step = NULL, state = "RUNNING", reason = "None") {
  script <- if (is.null(step)) "controller.sh" else paste0("steps/", step, "/job.sh")
  name <- paste0(basename(root), if (is.null(step)) "_controller" else paste0("_step", step))
  paste(id, state, name, reason, "/anywhere", file.path(root, "SWF", script), sep = "|")
}

# A built workflow tree with `n` steps, step 2 being an array of 10 tasks
make_tree <- function(cl, name, n = 4, group = NULL, label = name, ...) {
  old <- setwd(cl$proj)
  on.exit(setwd(old))
  suppressMessages({
    wf <- slurmworkflow::create_workflow(name, list(partition = "p1,p2"))
    for (i in seq_len(n)) {
      tmpl <- if (i == 2) {
        slurmworkflow::step_tmpl_map(identity, x = 1:10, max_array_size = 6)
      } else {
        slurmworkflow::step_tmpl_bash_lines("true")
      }
      wf <- slurmworkflow::add_workflow_step(wf, tmpl)
    }
    swf_notify(wf, "camp", "me@emory.edu", label = label,
               group = if (is.null(group)) label else group, ...)
  })
  root <- file.path(cl$proj, "workflows", name)
  # start_workflow.sh submits with the fake sbatch
  root
}

start <- function(cl, root, ..., now = t0) {
  res <- notify(cl, "start", ..., now = now,
                script = file.path(root, "notify", "notify.sh"))
  set_time(file.path(camp(cl), "members", paste0(basename(root), ".stamp")), now)
  res
}
set_time <- function(path, at) Sys.setFileTime(path, as.POSIXct(at, origin = "1970-01-01"))
camp <- function(cl) file.path(cl$proj, "data/run/.campaigns/camp")
log_file <- function(root, name, lines, at) {
  dir.create(file.path(root, "log"), showWarnings = FALSE)
  path <- file.path(root, "log", paste0(basename(root), "_", name, ".out"))
  cat(lines, file = path, sep = "\n", append = file.exists(path))
  set_time(path, at)
}
tick <- function(cl, now, ...) notify(cl, "tick", "camp", now = now, ...)$status
# Two looks a minute apart, the least it takes to call a member finished
tick2 <- function(cl, now) { tick(cl, now); tick(cl, now + 60) }
mails <- function(cl) {
  f <- list.files(file.path(camp(cl), "mail"), "[.]eml$", full.names = TRUE)
  lapply(f, function(x) {
    head <- readLines(x)
    list(
      subject = sub("\r$", "", sub("^Subject: ", "", grep("^Subject: ", head, value = TRUE))),
      head = sub("\r$", "", head),
      text = readLines(sub("eml$", "txt", x)),
      html = readLines(sub("eml$", "html", x))
    )
  })
}
subjects <- function(cl) vapply(mails(cl), `[[`, "", "subject")
has <- function(x, pattern) any(grepl(pattern, x, fixed = TRUE))

test_that("swf_notify writes the notify folder and leaves the workflow alone", {
  cl <- local_cluster()
  root <- make_tree(cl, "grid_a", group = "g", label = "a", daily = 8)
  conf <- readLines(file.path(root, "notify/member.conf"))
  expect_true(all(c("campaign=camp", "label=a", "group=g", "n_steps=4",
                    "arrays=2:10", "partition=p1,p2", "daily=8",
                    "mail_to=me@emory.edu") %in% conf))
  expect_equal(slurmworkflow::load_workflow(root)$n_steps, 4)

  old <- setwd(cl$proj)
  on.exit(setwd(old), add = TRUE)
  wf <- slurmworkflow::load_workflow("workflows/grid_a")
  expect_error(swf_notify(wf, "a b", "me@emory.edu"), "campaign")
  expect_error(swf_notify(wf, "a", "me"), "mail_to")
  expect_error(swf_notify(wf, "a", "me@emory.edu", daily = 24), "daily")
})

test_that("start launches, registers, and submits one notifier job", {
  cl <- local_cluster()
  root <- make_tree(cl, "grid_a")
  expect_equal(start(cl, root)$status, 0)
  calls <- readLines(file.path(cl$dir, "sbatch_calls"))
  expect_match(calls[1], "grid_a_controller")
  expect_match(calls[2], "--job-name=notify_proj_camp")
  expect_match(calls[2], "--dependency=singleton")
  expect_match(calls[2], "--partition=p1,p2")
  expect_true(file.exists(file.path(camp(cl), "members/grid_a.conf")))

  # Refused while its jobs are queued, or for a step it does not have
  queue(cl, swf_job(root, 1))
  expect_match(start(cl, root)$out, "already has jobs", all = FALSE)
  queue(cl)
  expect_match(start(cl, root, "-s", "5")$out, "no step 5", all = FALSE)
  # No second notifier while one is waiting
  queue(cl, "7|PENDING|notify_proj_camp|Dependency|x|y")
  root_b <- make_tree(cl, "grid_b")
  start(cl, root_b)
  calls <- readLines(file.path(cl$dir, "sbatch_calls"))
  expect_equal(sum(grepl("notify_proj_camp", calls)), 1)
})

test_that("a workflow that runs to its end sends one email", {
  cl <- local_cluster()
  root <- make_tree(cl, "grid_a", next_steps = "copy the tables")
  start(cl, root)
  queue(cl, swf_job(root, "5_1", 2), swf_job(root, "5_2", 2, "PENDING", "Priority"))
  expect_equal(tick(cl, t0 + 300), 0)
  expect_length(mails(cl), 0)

  log_file(root, "controller", "All steps are done", t0 + 500)
  for (i in 0:9) log_file(root, paste0("step2_5_", i), c("Workflow ran for:", "1 mins"), t0 + 400)
  queue(cl)
  expect_equal(tick(cl, t0 + 600), 10)
  expect_length(mails(cl), 0)
  expect_equal(tick(cl, t0 + 660), 20)
  expect_equal(subjects(cl), "[camp] Finished: grid_a; all 1 done")
  text <- mails(cl)[[1]]$text
  expect_true(has(text, "10 of 10 tasks finished."))
  expect_true(has(text, "Next: copy the tables"))
  # A standby job that starts afterwards has nothing to add
  expect_equal(tick(cl, t0 + 960), 20)
  expect_length(mails(cl), 1)
})

test_that("a chain that breaks is reported with its cause, then as finished", {
  cl <- local_cluster()
  slow <- make_tree(cl, "slow_urban", group = "slow", label = "slow urban")
  other <- make_tree(cl, "slowcal_urban", group = "slowcal", label = "slowcal urban")
  start(cl, slow)
  start(cl, other)
  log_file(slow, "controller", c("Step number 2 has been submitted", "Step number 3 has been submitted"), t0 + 500)
  kill <- "slurmstepd: error: *** JOB 77 ON node88 CANCELLED AT 2026-12-27T01:58:33 DUE TO TIME LIMIT ***"
  for (i in 0:6) log_file(slow, paste0("step2_5_", i), c("Workflow ran for:", "1 mins"), t0 + 400)
  log_file(slow, "step2_5_7", c("Workflow ran for:", "1 mins", kill), t0 + 400)
  for (i in 8:9) log_file(slow, paste0("step2_5_", i), kill, t0 + 400)
  log_file(slow, "step3_6_4294967294",
           c("Error: 2 of 10 batches are missing <a&b>", "Execution halted"), t0 + 500)
  queue(cl, swf_job(other, 8, 1))
  tick2(cl, t0 + 600)

  expect_equal(subjects(cl), "[camp] STOPPED: slow urban at step 3 of 4; 0 of 2 done, 1 to go")
  m <- mails(cl)[[1]]
  expect_true(has(m$text, "8 of 10 tasks finished; 2 killed (time limit), all on node88; 1 killed after finishing, nothing lost."))
  expect_true(has(m$text, "    Error: 2 of 10 batches are missing <a&b>"))
  expect_true(has(m$text, "./workflows/slow_urban/notify/notify.sh start -s 3"))
  expect_true(has(m$text, "slowcal urban: running. step 1 of 4: 1 running, 0 waiting"))
  # The HTML part holds the log text escaped
  html <- m$html
  expect_true(has(html, "missing &lt;a&amp;b&gt;"))
  expect_false(has(html, "<a&b>"))

  # Restarted from the merge: no second email until it ends
  start(cl, slow, "-s", "3", now = t0 + 1000)
  queue(cl, swf_job(other, 8, 1), swf_job(slow, 9, 3))
  tick(cl, t0 + 1200)
  expect_length(mails(cl), 1)
  log_file(slow, "controller", c("Step number 3 has been submitted", "All steps are done"), t0 + 1400)
  queue(cl, swf_job(other, 8, 1))
  tick2(cl, t0 + 1500)
  expect_equal(subjects(cl)[2], "[camp] Finished: slow; 1 of 2 done, 1 to go")
  m <- mails(cl)[[2]]
  expect_true(has(m$text, "Earlier launch: stopped at step 3 of 4"))
  # Threaded under the first email
  id <- sub("^Message-ID: ", "", grep("^Message-ID: ", mails(cl)[[1]]$head, value = TRUE))
  expect_true(paste0("References: ", id) %in% m$head)
})

test_that("a first step that fails, and a controller that never runs, are stops", {
  cl <- local_cluster()
  a <- make_tree(cl, "a")
  b <- make_tree(cl, "b")
  start(cl, a)
  start(cl, b)
  log_file(a, "controller", "Step number 1 has been submitted", t0 + 5)
  # Left from an earlier run of b: must not count
  log_file(b, "controller", "All steps are done", t0 - 5000)
  tick2(cl, t0 + 300)
  expect_equal(subjects(cl), "[camp] STOPPED: a, b; nothing left running (0 of 2 done)")
  text <- mails(cl)[[1]]$text
  expect_true(has(text, "STOPPED: a at step 1 of 4."))
  expect_true(has(text, "the job may have failed to launch"))
  expect_true(has(text, "STOPPED: b at the start. Its first controller never ran."))
})

test_that("a queue that cannot be read decides nothing", {
  cl <- local_cluster()
  a <- make_tree(cl, "a")
  start(cl, a)
  file.create(file.path(cl$dir, "squeue_fails"))
  expect_equal(tick(cl, t0 + 300), 10)
  expect_equal(tick(cl, t0 + 400), 10)
  file.remove(file.path(cl$dir, "squeue_fails"))
  # A listing without the notifier's own job is incomplete
  queue(cl)
  expect_equal(tick(cl, t0 + 500, job = "900"), 10)
  expect_equal(tick(cl, t0 + 600, job = "900"), 10)
  expect_length(mails(cl), 0)
  expect_length(list.files(file.path(camp(cl), "state")), 0)
})

test_that("a group waits for its workflows that were copied but not launched", {
  cl <- local_cluster()
  a <- make_tree(cl, "a", group = "g")
  b <- make_tree(cl, "b", group = "g")
  c <- make_tree(cl, "c")
  start(cl, a)
  start(cl, c)
  log_file(a, "controller", "All steps are done", t0 + 100)
  queue(cl, swf_job(c, 3, 1))
  tick2(cl, t0 + 300)
  expect_length(mails(cl), 0)
  start(cl, b, now = t0 + 400)
  log_file(b, "controller", "All steps are done", t0 + 500)
  tick2(cl, t0 + 600)
  expect_equal(subjects(cl), "[camp] Finished: g; 2 of 3 done, 1 to go")
})

test_that("stops within an hour are combined, and none is lost at the end", {
  cl <- local_cluster()
  roots <- vapply(c("a", "b", "c"), function(x) make_tree(cl, x), "")
  for (r in roots) {
    start(cl, r)
    log_file(r, "controller", "Step number 1 has been submitted", t0 + 5)
  }
  queue(cl, swf_job(roots[2], 2, 1), swf_job(roots[3], 3, 1))
  tick2(cl, t0 + 300)
  queue(cl, swf_job(roots[3], 3, 1))
  tick2(cl, t0 + 600)
  expect_length(mails(cl), 1)
  queue(cl)
  tick2(cl, t0 + 900)
  expect_equal(subjects(cl)[2], "[camp] STOPPED: b, c; nothing left running (0 of 3 done)")
})

test_that("jobs held in the queue are reported once", {
  cl <- local_cluster()
  a <- make_tree(cl, "a")
  start(cl, a)
  queue(cl, swf_job(a, 2, 1, "PENDING", "launch failed requeued held"))
  tick(cl, t0 + 300)
  expect_length(mails(cl), 0)
  tick(cl, t0 + 2400)
  tick(cl, t0 + 2700)
  expect_equal(subjects(cl), "[camp] HELD in the queue: a; 0 of 1 done, 1 to go")
})

test_that("a failed send is tried again, and gives up only after many", {
  cl <- local_cluster()
  a <- make_tree(cl, "a")
  start(cl, a)
  log_file(a, "controller", "All steps are done", t0 + 100)
  file.create(file.path(cl$dir, "curl_fails"))
  expect_equal(tick2(cl, t0 + 300), 0)
  expect_length(mails(cl), 0)
  for (i in 1:10) expect_equal(tick(cl, t0 + 600 + i), 0)
  expect_equal(tick(cl, t0 + 700), 30)
  file.remove(file.path(cl$dir, "curl_fails"))
  expect_equal(tick(cl, t0 + 800), 20)
  expect_equal(subjects(cl), "[camp] Finished: a; all 1 done")
})

test_that("the daily status is sent once a day, and only when asked for", {
  cl <- local_cluster()
  a <- make_tree(cl, "a", daily = 8)
  noon <- as.numeric(as.POSIXct("2026-12-26 12:00:00"))
  start(cl, a, now = noon)
  queue(cl, swf_job(a, 2, 1))
  tick(cl, noon + 600)
  tick(cl, noon + 19 * 3600)      # 7 am
  expect_length(mails(cl), 0)
  tick(cl, noon + 20.1 * 3600)    # after 8 am
  tick(cl, noon + 21 * 3600)
  expect_equal(subjects(cl), "[camp] Status: 0 of 1 done, 1 running or waiting, 0 stopped")
})

test_that("raw jobs are watched by name and directory, or by id", {
  cl <- local_cluster()
  add <- function(label, ..., now = t0) {
    notify(cl, "add", "camp", "--mail-to", "me@emory.edu", "--partition", "p1",
           "--group", "e0", "--label", label, "--ok-re", "Validation \\(status 0\\)",
           "--log", paste0(label, "_fit.out"), "--ok-log", paste0(label, "_post.out"),
           ..., now = now)
  }
  in_proj <- function(f) file.path(cl$proj, f)
  ok <- "Validation (status 0): today"
  writeLines(ok, in_proj("MS_post.out"))
  writeLines(c(ok, "Missing fit"), in_proj("GA_post.out"))
  writeLines("the fit's error", in_proj("GA_fit.out"))
  # MS ended before it was registered, GA failed on a retry after a success
  for (s in c("MS", "GA", "IN")) {
    expect_equal(add(s, "--jobs", paste0("fit_", s, ",post_", s), "--attach")$status, 0)
  }
  add("CA", "--jobs", "500")
  # IN runs here, a job named like GA's runs in another directory
  queue(cl,
        paste("11|RUNNING|fit_IN|None", cl$proj, "x", sep = "|"),
        paste("12|PENDING|post_IN|Dependency", cl$proj, "x", sep = "|"),
        "13|RUNNING|fit_GA|None|/elsewhere|x",
        "500_3|RUNNING|any|None|/elsewhere|x")
  tick2(cl, t0 + 300)
  expect_equal(subjects(cl), "[camp] STOPPED: e0 GA; 1 of 4 done, 2 to go")
  text <- mails(cl)[[1]]$text
  expect_true(has(text, "- e0 MS: done"))
  expect_true(has(text, "- e0 IN: running. 1 running, 1 waiting"))
  expect_true(has(text, "- e0 CA: running"))
  expect_true(has(text, "      the fit's error"))

  # Without --attach, a success line older than the registration does not count
  set_time(in_proj("MS_post.out"), t0 - 100)
  notify(cl, "add", "camp", "--group", "e1", "--label", "MS", "--jobs", "x",
         "--ok-log", "MS_post.out", "--ok-re", "Validation", now = t0 + 400)
  tick2(cl, t0 + 4500)
  expect_true(has(mails(cl)[[2]]$text, "- e1 MS: STOPPED"))

  # A job resubmitted by hand while others run is followed again
  others <- c(paste("11|RUNNING|fit_IN|None", cl$proj, "x", sep = "|"),
              "500_3|RUNNING|any|None|/elsewhere|x")
  queue(cl, others, paste("14|RUNNING|fit_GA|None", cl$proj, "x", sep = "|"))
  tick(cl, t0 + 5000)
  queue(cl, others)
  tick2(cl, t0 + 9000)
  expect_equal(subjects(cl)[3], "[camp] STOPPED: e0 GA; 1 of 5 done, 2 to go")
  expect_true(has(mails(cl)[[3]]$text, "Earlier launch: stopped"))

  expect_match(notify(cl, "add", "camp", "--label", "x", "--jobs", "1")$out,
               "ok-log", all = FALSE)
})

test_that("runs that end within a minute of each other share an email", {
  cl <- local_cluster()
  a <- make_tree(cl, "a")
  b <- make_tree(cl, "b")
  start(cl, a)
  start(cl, b)
  for (r in c(a, b)) log_file(r, "controller", "All steps are done", t0 + 250)
  queue(cl, swf_job(b, 2))
  tick(cl, t0 + 300)
  queue(cl)
  expect_equal(tick(cl, t0 + 360), 10)
  expect_length(mails(cl), 0)
  tick(cl, t0 + 420)
  expect_equal(subjects(cl), "[camp] Finished: a, b; all 2 done")
})

test_that("a large campaign is shown by group", {
  cl <- local_cluster()
  for (g in c("e0", "e1")) for (s in LETTERS[1:9]) {
    writeLines("ok", file.path(cl$proj, paste0(g, s)))
    notify(cl, "add", "camp", "--mail-to", "me@emory.edu", "--partition", "p",
           "--group", g, "--label", s, "--jobs", paste0("j", g, s),
           "--ok-log", paste0(g, s), "--ok-re", "^ok$", "--attach")
  }
  jobs <- paste("1|RUNNING", c("je1C", "je0B"), "None", cl$proj, "x", sep = "|")
  queue(cl, jobs)
  tick2(cl, t0 + 300)
  expect_length(mails(cl), 0)
  queue(cl, jobs[1])
  tick2(cl, t0 + 900)
  expect_equal(subjects(cl), "[camp] Finished: e0; 17 of 18 done, 1 to go")
  text <- mails(cl)[[1]]$text
  expect_true(has(text, "- e0: 9 done (A, B, C, D, E, F, G, H, I)"))
  expect_true(has(text, "- e1: 8 done (A, B, D, E, F, G, H, I); 1 running (C)"))
})

test_that("a group that had finished before it was attached is not announced", {
  cl <- local_cluster()
  for (g in c("e0", "e1")) for (s in c("MS", "GA")) {
    writeLines("ok", file.path(cl$proj, paste0(g, s)))
    notify(cl, "add", "camp", "--mail-to", "me@emory.edu", "--partition", "p",
           "--group", g, "--label", s, "--jobs", paste0("j", g, s),
           "--ok-log", paste0(g, s), "--ok-re", "^ok$", "--attach")
  }
  job <- function(name) paste("1|RUNNING", name, "None", cl$proj, "x", sep = "|")
  queue(cl, job("je1MS"))
  tick2(cl, t0 + 300)
  expect_length(mails(cl), 0)
  # It is news again once one of its jobs is rerun
  queue(cl, job("je0GA"))
  tick2(cl, t0 + 900)
  expect_equal(subjects(cl), "[camp] Finished: e1; 3 of 4 done, 1 to go")
  expect_true(has(mails(cl)[[1]]$text, "- e0 MS: done"))
  queue(cl)
  tick2(cl, t0 + 1500)
  expect_equal(subjects(cl)[2], "[camp] Finished: e0; all 4 done")
})

test_that("status prints the report and changes nothing", {
  cl <- local_cluster()
  a <- make_tree(cl, "a")
  start(cl, a)
  queue(cl, swf_job(a, 2, 1))
  tick(cl, t0 + 300)
  files <- function() {
    f <- list.files(camp(cl), recursive = TRUE, full.names = TRUE)
    tools::md5sum(f)
  }
  before <- files()
  queue(cl)
  out <- notify(cl, "status", "camp", now = t0 + 600)$out
  expect_true(has(out, "left the queue, being checked"))
  expect_identical(files(), before)
  expect_length(mails(cl), 0)
})

test_that("the deploy doctor does not count the notifier as a task", {
  for (f in c("deploy_doctor.sh", "degen_watch.sh")) {
    lines <- grep("~ pat", readLines(hpc_doctor_script(f)), value = TRUE)
    expect_true(all(grepl("!~ /^notify_/", lines, fixed = TRUE)))
  }
})
