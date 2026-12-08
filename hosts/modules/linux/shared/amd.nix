{pkgs, ...}: {
  hardware.graphics = {
    extraPackages = with pkgs; [
      rocmPackages.clr.icd
    ];
  };

  environment.systemPackages = with pkgs; [
    amdgpu_top
    nvtop
    rocmPackages.amdsmi
  ];
}
