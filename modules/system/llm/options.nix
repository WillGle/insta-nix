{ lib, ... }:
{
  options.instaNix.llm.memoryBudgetGiB = lib.mkOption {
    type = lib.types.nullOr lib.types.ints.positive;
    default = null;
    description = "Host override for llmfit's detected memory budget.";
  };
}
