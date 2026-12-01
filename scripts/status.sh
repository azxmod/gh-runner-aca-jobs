#!/usr/bin/env bash
# Shows recent job executions and, optionally, logs of the latest one.
# Usage: scripts/status.sh [--logs]
source "$(dirname "$0")/lib.sh"
require az
load_config

log "Executions of $JOB_NAME (newest first)"
az containerapp job execution list -n "$JOB_NAME" -g "$RESOURCE_GROUP" -o table \
  --query 'sort_by([], &properties.startTime) | reverse(@) | [:15].{Status: properties.status, Name: name, Start: properties.startTime, End: properties.endTime}'

if [[ "${1:-}" == "--logs" ]]; then
  latest=$(az containerapp job execution list -n "$JOB_NAME" -g "$RESOURCE_GROUP" \
    --query 'sort_by([], &properties.startTime) | [-1].name' -o tsv)
  [[ -n "$latest" ]] || die "no executions yet"
  log "Console logs of $latest (Log Analytics, may lag a few minutes)"
  ws=$(az containerapp env show -n "$ENVIRONMENT_NAME" -g "$RESOURCE_GROUP" \
    --query properties.appLogsConfiguration.logAnalyticsConfiguration.customerId -o tsv)
  az monitor log-analytics query -w "$ws" -o tsv --analytics-query "
    ContainerAppConsoleLogs_CL
    | where ContainerGroupName_s startswith '$latest'
    | project TimeGenerated, Log_s
    | order by TimeGenerated asc" 2>/dev/null \
  || az monitor log-analytics query -w "$ws" -o tsv --analytics-query "
    ContainerAppConsoleLogs
    | where ContainerGroupName startswith '$latest'
    | project TimeGenerated, Log
    | order by TimeGenerated asc"
fi
