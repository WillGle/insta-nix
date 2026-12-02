{
  instaNix = {
    sway = {
      outputConfig = "output eDP-1 mode 3072x1920@60Hz scale 1.5";
      recorderDevice = "/dev/dri/by-path/pci-0000:65:00.0-render";
    };
    llm.memoryBudgetGiB = 22;
  };
  zramSwap.memoryPercent = 37;
}
