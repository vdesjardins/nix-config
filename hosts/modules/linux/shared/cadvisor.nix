{...}: {
  services.cadvisor = {
    enable = true;

    port = 5000;

    # Image labels (Home Assistant alone adds ~20) become empty-valued series
    # labels on every cgroup; cAdvisor still exports id, name and image.
    extraOptions = ["--store_container_labels=false"];
  };
}
