# The deployment's settings (spec 013, DEC-48): no defaults here. scripts/tf.sh reads them from
# config/runtime.yaml and passes them as TF_VAR_*, so every Terraform call goes through it.
# Identifiers, not secrets: one repository, one project (FR-CFG-01).

variable "project_id" {
  description = "The GCP project that runs the runtime (gcp.project)."
  type        = string
}

variable "billing_account" {
  description = "The billing account the project is billed to (gcp.billing_account)."
  type        = string
}

variable "region" {
  description = "Region for everything regional (gcp.region, DEC-35)."
  type        = string
}

variable "repo" {
  description = "The target repository on GitHub, owner/name (repo.name)."
  type        = string
}

variable "repo_branch" {
  description = "The branch a run clones and whose pushes start a run (repo.branch, spec 012)."
  type        = string
}

variable "claude_model" {
  description = "The model of every run (run.model, DEC-33)."
  type        = string
}

variable "max_budget_usd" {
  description = "Spend cap per run in US dollars (run.max_budget_usd, DEC-20)."
  type        = string
}

variable "max_turns" {
  description = "Turn cap per run (run.max_turns, DEC-20)."
  type        = string
}

variable "bot_name" {
  description = "Git author and committer name of the run's commits (bot.name, DEC-17)."
  type        = string
}

variable "bot_email" {
  description = "Git author and committer email of the run's commits (bot.email, DEC-17)."
  type        = string
}

variable "budget_currency" {
  description = "The billing account's currency (cost.currency): the Budget API takes no other."
  type        = string
}

variable "budget_amount" {
  description = "The monthly budget in that currency (cost.budget_amount, DEC-05)."
  type        = string
}

variable "database" {
  description = "The target's test database, a sidecar of every execution (database, spec 014, DEC-49); null for none."
  type = object({
    image    = string
    port     = number
    name     = string
    user     = string
    password = string # a throwaway value: the database lives for one execution (DEC-40)
    env      = optional(map(string), {})
  })
}

variable "build_command" {
  description = "The command that builds and tests the target, for the build probe (probe.build_command, spec 014); empty for none."
  type        = string
}

variable "image_tag" {
  description = "Tag of the run image to deploy: a git commit, written by scripts/cloud-build.sh (DEC-43)."
  type        = string
}

variable "probes" {
  description = "Create the one-off probe jobs of spec 008 (SIGTERM, sidecar, and the build probe when probe.build_command is set). Apply again without it to remove them."
  type        = bool
  default     = false
}

variable "receiver_image_tag" {
  description = "Tag of the receiver image to deploy: a git commit, written by scripts/cloud-build.sh receiver (spec 009)."
  type        = string
}

variable "receiver_probes" {
  description = "Create the two Scheduler probe jobs of spec 009 (AC-4). Apply again without it to remove them."
  type        = bool
  default     = false
}
