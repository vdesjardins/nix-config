{...}: {
  services.victoriatraces = {
    enable = true;
    listenAddress = ":10428";
    retentionPeriod = "7d";
  };

  # Falcon's firewall is disabled. Keep trace ingestion and queries private
  # to localhost and the encrypted Tailscale network instead of publishing them.
  systemd.services.victoriatraces.serviceConfig = {
    IPAddressDeny = "any";
    IPAddressAllow = ["localhost" "100.64.0.0/10" "fd7a:115c:a1e0::/48"];
  };
}
