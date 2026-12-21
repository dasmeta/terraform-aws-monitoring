# Use a Region where no other module manages a GuardDuty detector.
module "guardduty" {
  source = "../.."

  detector = {
    configs = {
      finding_publishing_frequency = "ONE_HOUR"
      filters = {
        high_severity = {
          action = "NOOP"
          rank   = 1
          finding_criteria = {
            criterion = { severity = { greater_than_or_equal = 7 } }
          }
        }
      }
    }
  }
}
