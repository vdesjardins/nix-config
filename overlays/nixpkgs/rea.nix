_inputs: _final: prev: {
  # WAITING(rea): Restore the default Node runtime once the source build accepts Node 26.
  rea = prev.rea.override {nodejs = prev.nodejs_24;};
}
