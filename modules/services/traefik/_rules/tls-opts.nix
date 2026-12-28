{ ... }:
{
  services.traefik.dynamicConfigOptions.tls.options = {
    # Traefik applies `default` to every router that names no options of its own,
    # and to clients that send no SNI, which `sniStrict` then rejects.
    # TLS 1.3 fixes the cipher suites to AEADs. The curves follow NSA advisory
    # PP-26-4956: RFC 10024 hybrids first (X25519MLKEM768 is what browsers offer),
    # then only the CNSA-approved classical curves.
    default = {
      minVersion = "VersionTLS13";
      sniStrict = true;
      curvePreferences = [
        "X25519MLKEM768"
        "SecP384r1MLKEM1024"
        "SecP256r1MLKEM768"
        "CurveP384"
        "CurveP521"
      ];
    };

    # Traefik's built-in defaults (TLS 1.2, Go's secure suites and curves), for
    # routes old clients must reach, e.g. TVs whose web engine predates TLS 1.3.
    tls12-compat.minVersion = "VersionTLS12";
  };
}
