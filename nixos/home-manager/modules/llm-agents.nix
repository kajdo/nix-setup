# https://github.com/numtide/llm-agents.nix
#
# NOTE: prebuilt binaries come from the numtide cache configured in
# nixos-modules/core/nix.nix - remove that block and these compile from source.
#
# hermes-agent extras (provider SDKs, MCP, messaging gateways, ...) are chosen at
# build time, because the package sets HERMES_DISABLE_LAZY_INSTALLS=1. Default is
# a full set (~700 MB closure). Trim with:
#   (llmAgents.hermes-agent.override { extras = [ "anthropic" "mcp" "messaging" ]; })
{ config, pkgs, inputs, ... }:

let
  llmAgents = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system};
in
{
  home.packages = [
    llmAgents.pi
    llmAgents.hermes-agent
  ];
}
