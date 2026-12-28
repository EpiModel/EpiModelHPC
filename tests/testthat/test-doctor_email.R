# Runs one sweep of the doctor against a fake cluster with one hung task that is
# out of restarts, the only case it emails about.

skip_on_os("windows")
has_bash4 <- function() {
  v <- suppressWarnings(system2("bash", c("-c", shQuote("echo $BASH_VERSINFO")), stdout = TRUE))
  length(v) == 1 && as.integer(v) >= 4
}
skip_if(Sys.which("bash") == "" || !has_bash4(), "bash 4 not available")

sweep <- function(dir, mail_to = "me@emory.edu") {
  suppressWarnings(system2(
    "bash", c(shQuote(hpc_doctor_script("degen_watch.sh")), "--requeue"),
    stdout = TRUE, stderr = TRUE,
    env = c(paste0("PATH=", dir, ":", Sys.getenv("PATH")), "USER=me",
            "PATTERN=calib", "RECHECK=0", "SLURM_JOB_ID=1",
            paste0("MAIL_TO=", shQuote(mail_to)),
            paste0("STATE_FILE=", file.path(dir, "ledger")))
  ))
}

fake_cluster <- function(curl_status = 0, mail_status = 1) {
  dir <- tempfile("doctor")
  dir.create(dir)
  fake <- function(name, lines) {
    writeLines(c("#!/bin/bash", lines), file.path(dir, name))
    Sys.chmod(file.path(dir, name), "0755")
  }
  fake("squeue", "case \"$*\" in *%M*) echo 1:00:00 ;; *) echo '50_3|node1|calib_step2' ;; esac")
  fake("ssh", "echo 'jobid=53 taskid=50_3 nproc=9 med_cpu=0 top_cpu=0 dstate=0'")
  fake("scontrol", "echo 'JobId=53 ArrayTaskId=3 Restarts=3'")
  fake("curl", c(paste0("echo \"$@\" > '", dir, "/curl_args'"), paste0("cat > '", dir, "/message'"),
                 "echo 'curl: (7) no route' >&2", paste("exit", curl_status)))
  fake("mail", c("cat > /dev/null", paste("exit", mail_status)))
  dir
}

test_that("an exhausted task is emailed once, straight to the mail server", {
  dir <- fake_cluster()
  on.exit(unlink(dir, recursive = TRUE))
  out <- sweep(dir)
  expect_match(out, "!! EXHAUSTED 50_3", all = FALSE, fixed = TRUE)
  expect_match(out, "emailed me@emory.edu", all = FALSE, fixed = TRUE)
  expect_match(readLines(file.path(dir, "curl_args")),
               "smtp://emory-edu.mail.protection.outlook.com:25/", fixed = TRUE)
  msg <- readLines(file.path(dir, "message"))
  expect_true("Subject: deploy doctor: 50_3 exhausted its restarts\r" %in% msg)
  expect_match(msg, "^task 50_3 exhausted 3 restarts and is still hung on node1", all = FALSE)

  unlink(file.path(dir, "message"))
  sweep(dir)
  expect_false(file.exists(file.path(dir, "message")))
})

test_that("an email that cannot be sent is reported in the log", {
  dir <- fake_cluster(curl_status = 7)
  on.exit(unlink(dir, recursive = TRUE))
  expect_match(sweep(dir), "email to me@emory.edu NOT sent: curl: (7) no route",
               all = FALSE, fixed = TRUE)
})

test_that("the mail command is the fallback, and the only way for a bare user name", {
  dir <- fake_cluster(curl_status = 7, mail_status = 0)
  on.exit(unlink(dir, recursive = TRUE))
  expect_match(sweep(dir), "local mail command", all = FALSE, fixed = TRUE)
  unlink(file.path(dir, c("ledger", "message")))
  expect_match(sweep(dir, "me"), "local mail command", all = FALSE, fixed = TRUE)
  expect_false(file.exists(file.path(dir, "message")))
})
