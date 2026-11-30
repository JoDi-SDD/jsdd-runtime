# One-off probe jobs. Spec 008's jobs exist only while applied with -var probes=true (the build
# probe also needs probe.build_command in the configuration, spec 014), and
# spec 009's two Scheduler jobs only with -var receiver_probes=true; an apply without the
# variable removes them. Run them with scripts/run-probes.sh and scripts/check-reject.sh.

locals {
  probe_count = var.probes ? 1 : 0

  # Logs a tick every second and the moment SIGTERM arrives; the last tick shows when the kill came.
  sigterm_script = <<-EOT
    trap 'echo "probe-sigterm $(date +%s)"' TERM
    echo "probe-start $(date +%s)"
    while true; do echo "probe-tick $(date +%s)"; sleep 1; done
  EOT

  # Waits for the database sidecar, then exits 0 while PostgreSQL keeps running.
  sidecar_script = <<-EOT
    until nc -z localhost 5432; do sleep 1; done
    echo "probe-db-ready $(date +%s)"
    sleep 5
    echo "probe-main-exit $(date +%s)"
    exit 0
  EOT

  # The target's build command (probe.build_command, in BUILD_COMMAND) against the configured
  # database sidecar, with wall time and peak memory (spec 008 AC-11, spec 014).
  build_script = <<-EOT
    set -u
    git config --global credential.https://github.com.helper '!f() { test "$1" = get || exit 0; echo username=x-access-token; echo "password=$${GH_TOKEN}"; }; f'
    git clone --quiet --branch ${var.repo_branch} ${local.repo_url} /home/runner/work
    cd /home/runner/work
    # Cloud Run exposes no cgroup memory files here: sample the instance's used memory
    # (MemTotal - MemAvailable, in KiB) and the summed RSS of all processes, once a second.
    ( pu=0; pr=0; while true; do
        u=$(awk '/^MemTotal:/ {t=$2} /^MemAvailable:/ {a=$2} END {print t-a}' /proc/meminfo)
        r=$(ps -eo rss= | awk '{s+=$1} END {print s+0}')
        if [ "$u" -gt "$pu" ]; then pu=$u; echo "$pu" >/tmp/peak-used; fi
        if [ "$r" -gt "$pr" ]; then pr=$r; echo "$pr" >/tmp/peak-rss; fi
        sleep 1
      done ) &
    sampler=$!
    start=$(date +%s)
    bash -c "$${BUILD_COMMAND}"; rc=$?
    end=$(date +%s)
    kill "$sampler" 2>/dev/null
    echo "probe-build-exit $rc"
    echo "probe-build-wall-seconds $((end - start))"
    echo "probe-memory-total-kib $(awk '/^MemTotal:/ {print $2}' /proc/meminfo)"
    echo "probe-memory-peak-used-kib $(cat /tmp/peak-used 2>/dev/null || echo none)"
    echo "probe-memory-peak-rss-kib $(cat /tmp/peak-rss 2>/dev/null || echo none)"
    exit "$rc"
  EOT
}

resource "google_cloud_run_v2_job" "probe_sigterm" {
  count               = local.probe_count
  name                = "sdd-probe-sigterm"
  location            = var.region
  deletion_protection = false

  template {
    template {
      max_retries = 0
      timeout     = "120s"
      containers {
        image   = "busybox:1.37"
        command = ["sh", "-c", local.sigterm_script]
      }
    }
  }
  depends_on = [google_project_service.apis]
}

resource "google_cloud_run_v2_job" "probe_sidecar" {
  count               = local.probe_count
  name                = "sdd-probe-sidecar"
  location            = var.region
  deletion_protection = false

  template {
    template {
      max_retries = 0
      timeout     = "600s"
      containers {
        name       = "main"
        image      = "busybox:1.37"
        command    = ["sh", "-c", local.sidecar_script]
        depends_on = ["db"]
      }
      containers {
        name  = "db"
        image = "postgres:18-alpine"
        env {
          name  = "POSTGRES_PASSWORD"
          value = "probe" # this probe measures Cloud Run, not the target: its own throwaway value
        }
        startup_probe {
          tcp_socket {
            port = 5432
          }
          period_seconds    = 2
          timeout_seconds   = 1
          failure_threshold = 30
        }
      }
    }
  }
  depends_on = [google_project_service.apis]
}

resource "google_cloud_run_v2_job" "probe_build" {
  count               = var.probes && var.build_command != "" ? 1 : 0
  name                = "sdd-probe-build"
  location            = var.region
  deletion_protection = false

  template {
    template {
      service_account = google_service_account.job.email
      max_retries     = 0
      timeout         = "3600s"

      containers {
        name       = "run"
        image      = local.run_image
        command    = ["bash", "-c", local.build_script]
        depends_on = var.database == null ? null : ["db"]
        resources {
          limits = {
            cpu    = "2"
            memory = "8Gi"
          }
        }
        dynamic "env" {
          for_each = try(var.database.env, {})
          content {
            name  = env.key
            value = env.value
          }
        }
        env {
          name  = "BUILD_COMMAND"
          value = var.build_command
        }
        env {
          name = "GH_TOKEN"
          value_source {
            secret_key_ref {
              secret  = local.run_secrets.GH_TOKEN.secret
              version = local.run_secrets.GH_TOKEN.version
            }
          }
        }
      }

      dynamic "containers" {
        for_each = local.db
        content {
          name  = "db"
          image = containers.value.image
          resources {
            limits = {
              cpu    = "1"
              memory = "1Gi"
            }
          }
          env {
            name  = "POSTGRES_DB"
            value = containers.value.name
          }
          env {
            name  = "POSTGRES_USER"
            value = containers.value.user
          }
          env {
            name  = "POSTGRES_PASSWORD"
            value = containers.value.password
          }
          startup_probe {
            tcp_socket {
              port = containers.value.port
            }
            period_seconds    = 2
            timeout_seconds   = 1
            failure_threshold = 30
          }
        }
      }
    }
  }
  depends_on = [google_secret_manager_secret_iam_member.job_github]
}

# Spec 009 AC-4: two callers the receiver must turn away. Each is a Scheduler job that T8 fires
# by hand; a yearly schedule rather than `paused`, so a forced run doesn't depend on how
# Scheduler treats paused jobs. Scheduler mints the tokens, so no one needs a token-creator role.
locals {
  receiver_probe_count = var.receiver_probes ? 1 : 0
}

# Signed by the sweep's own account, but for another audience: 401.
resource "google_cloud_scheduler_job" "probe_wrong_audience" {
  count            = local.receiver_probe_count
  name             = "sdd-probe-wrong-audience"
  region           = var.region
  description      = "Spec 009 AC-4 probe: the sweep's account, wrong audience"
  schedule         = "0 0 1 1 *"
  time_zone        = "Etc/UTC"
  attempt_deadline = "60s"

  http_target {
    http_method = "POST"
    uri         = "${local.receiver_url}/sweep"
    oidc_token {
      service_account_email = google_service_account.scheduler.email
      audience              = "https://example.invalid"
    }
  }
}

# The right audience, but signed by another account of the project (the job's): 403.
resource "google_cloud_scheduler_job" "probe_wrong_account" {
  count            = local.receiver_probe_count
  name             = "sdd-probe-wrong-account"
  region           = var.region
  description      = "Spec 009 AC-4 probe: right audience, another account"
  schedule         = "0 0 1 1 *"
  time_zone        = "Etc/UTC"
  attempt_deadline = "60s"

  http_target {
    http_method = "POST"
    uri         = "${local.receiver_url}/sweep"
    oidc_token {
      service_account_email = google_service_account.job.email
      audience              = local.receiver_url
    }
  }
}
