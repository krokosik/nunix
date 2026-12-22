{ ... }:
{
  flake.modules.nixos.lab-telegraf =
    { config, lib, ... }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.modules) mkIf;
      inherit (lib.meta) getExe';
    in
    {
      sops = {
        secrets.lab_influxdb_token = { };

        templates."lab-telegraf.env".content = ''
          INFLUXDB_TOKEN=${config.sops.placeholder.lab_influxdb_token}
        '';
      };

      services.telegraf = {
        enable = true;
        environmentFiles = singleton config.sops.templates."lab-telegraf.env".path;
        extraConfig = {
          agent = {
            interval = "10s";
            round_interval = true;
            metric_batch_size = 1000;
            metric_buffer_limit = 30000;
            collection_jitter = "0s";
            flush_interval = "10s";
            flush_jitter = "0s";
            precision = "0s";
            omit_hostname = false;
            skip_processors_after_aggregators = true;
          };
          outputs.influxdb_v2 = {
            urls = [ "http://qotex.qot.internal:8086" ];
            token = "$INFLUXDB_TOKEN";
            organization = "lab";
            bucket = "telegraf";
            bucket_tag = "destination_bucket";
            exclude_bucket_tag = true;
          };
          inputs = {
            cpu = {
              percpu = true;
              totalcpu = true;
              collect_cpu_time = false;
              report_active = false;
              core_tags = false;
            };
            disk.ignore_fs = [
              "tmpfs"
              "devtmpfs"
              "devfs"
              "iso9660"
              "overlay"
              "aufs"
              "squashfs"
            ];
            diskio = { };
            kernel = { };
            mem = { };
            processes = { };
            swap = { };
            system = { };
            temp = { };
            net = {
              interfaces = [
                "en*"
                "eth*"
                "wl*"
              ];
              ignore_protocol_stats = true;
            };
            netstat = { };
            nvidia_smi = mkIf config.hardware.nvidia.enabled {
              tags.destination_bucket = "pc";
              bin_path = getExe' config.hardware.nvidia.package "nvidia-smi";
            };
          };
        };
      };
    };
}
