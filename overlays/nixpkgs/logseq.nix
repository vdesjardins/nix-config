_inputs: _final: prev: {
  # WAITING(logseq-og): Restore the default Node runtime when Electron packaging completes on Node 26.
  logseq-og = prev.logseq-og.override {nodejs-slim = prev.nodejs-slim_24;};
}
