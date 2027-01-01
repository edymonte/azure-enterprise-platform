# One-time adoption of resources created/moved with the Azure CLI on 2026-12-26.
# Delete this file after the first successful apply: on a fresh environment the
# import blocks fail because the resources do not exist yet.
removed {
  from = azurerm_monitor_action_group.platform

  lifecycle {
    destroy = false
  }
}

import {
  to = azurerm_resource_group.cost
  id = "/subscriptions/${var.subscription_id}/resourceGroups/rg-${var.org}-cost-${var.environment}"
}

import {
  to = azurerm_monitor_action_group.cost
  id = "/subscriptions/${var.subscription_id}/resourceGroups/rg-${var.org}-cost-${var.environment}/providers/Microsoft.Insights/actionGroups/ag-${var.org}-platform-${var.environment}"
}
