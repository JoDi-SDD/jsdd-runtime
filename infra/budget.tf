# The monthly budget (€20 for the owner's deployment) with email alerts at 50%, 90% and 100% (spec 007 R4, DEC-05).
# The €18 Cloud Run spend cap is not here: Terraform can't create it yet (DEC-42,
# scripts/spend-cap.sh).

resource "google_project_service" "billingbudgets" {
  service = "billingbudgets.googleapis.com"
  # The script-managed spend cap uses this API too, so a destroy must not turn it off.
  disable_on_destroy = false
}

data "google_project" "this" {
  project_id = var.project_id
}

locals {
  # The sign in the budget's name: "sdd-runtime monthly €20" for EUR 20, as before spec 013.
  currency_sign = lookup({ EUR = "€", USD = "$", GBP = "£" }, var.budget_currency, "${var.budget_currency} ")
}

resource "google_billing_budget" "monthly" {
  billing_account = var.billing_account
  display_name    = "sdd-runtime monthly ${local.currency_sign}${var.budget_amount}"

  budget_filter {
    # The project number, not the ID: the API stores numbers, so an ID would show a diff on every plan.
    projects        = ["projects/${data.google_project.this.number}"]
    calendar_period = "MONTH"
  }

  amount {
    specified_amount {
      currency_code = var.budget_currency
      units         = var.budget_amount
    }
  }

  threshold_rules {
    threshold_percent = 0.5
    spend_basis       = "CURRENT_SPEND"
  }
  threshold_rules {
    threshold_percent = 0.9
    spend_basis       = "CURRENT_SPEND"
  }
  threshold_rules {
    threshold_percent = 1.0
    spend_basis       = "CURRENT_SPEND"
  }

  # No all_updates_rule: the billing account's admins and users get the emails (default).

  depends_on = [google_project_service.billingbudgets]
}

# scripts/check-budget.sh finds the budget by this name.
output "budget_display_name" {
  value = google_billing_budget.monthly.display_name
}
