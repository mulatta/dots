{
  networking = {
    useDHCP = false;
    interfaces.enp1s0.useDHCP = true;
    interfaces.enp2s0.useDHCP = true;
  };
}
