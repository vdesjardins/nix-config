{
  lib,
  writers,
}:
(writers.writePython3Bin "mcp-home-assistant" {
  flakeIgnore = ["E501" "E203" "W503"];
} (builtins.readFile ./server.py)).overrideAttrs (old: {
  meta =
    (old.meta or {})
    // {
      description = "Read-only Home Assistant MCP server using the REST API";
      mainProgram = "mcp-home-assistant";
      license = lib.licenses.mit;
    };
})
