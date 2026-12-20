# Read records from newest to oldest. Stop at the start of the requested turn.
def codex($row):
  $row.payload as $event
  | if $event.turn_id != .turn then .
    elif $event.type == "task_started" then
      ($event.root_turn_id // .turn) as $root
      | if $root == .turn then .done = true else .turn = $root end
    elif $event.type == "item_completed" and $event.item.type == "FileChange"
         and $event.item.status == "completed" then
      .paths += [$event.item.changes | to_entries[] | .key, (.value.move_path // empty)]
    else . end;

def claude($row):
  ($row.message.content | if type == "array" then . else [] end) as $blocks
  | if $row.isSidechain then .
    elif $row.type == "assistant" then
      .results as $results
      | .paths += [$blocks[] | select(.type == "tool_use" and (.id as $id | $results[$id]))
        | select(.name == "Edit" or .name == "Write" or .name == "MultiEdit" or .name == "NotebookEdit")
        | (.input.file_path // .input.notebook_path)]
    elif $row.type == "user" then
      if any($blocks[]; .type == "tool_result") then
        reduce ($blocks[] | select(.type == "tool_result" and (.is_error | not))) as $result
          (.; .results[$result.tool_use_id] = true)
      elif $row.isMeta or $row.isCompactSummary or $row.rowSource == "harness" then .
      else .done = true end
    else . end;

first(foreach (inputs, null) as $row (
  {turn: $turn, paths: [], results: {}};
  if $row == null then error("No start record for this turn")
  elif $row.type == "event_msg" then codex($row)
  else claude($row) end;
  select(.done)
)) | .paths | unique[] | ., "\u0000"
