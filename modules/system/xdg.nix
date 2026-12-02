{
  flake.modules.homeManager.xdg =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      browser = "zen-beta.desktop";
      editor = "codium.desktop";
      imageViewer = "imv.desktop";
      mailClient = "HEY.desktop";
      vectorEditor = "org.inkscape.Inkscape.desktop";
      videoPlayer = "vlc.desktop";
      torrent = "qbittorrent.desktop";
    in
    {
      home.packages = with pkgs; [
        xdg-utils
        xdg-terminal-exec
      ];

      xdg = {
        enable = true;

        mime.enable = true;

        "terminal-exec" = {
          enable = true;
          settings.default = [
            "ghostty.desktop"
            "alacritty.desktop"
            "kitty.desktop"
          ];
        };

        mimeApps = {
          enable = true;
          defaultApplications = {
            "image/png" = imageViewer;
            "image/jpeg" = imageViewer;
            "image/gif" = imageViewer;
            "image/webp" = imageViewer;
            "image/bmp" = imageViewer;
            "image/tiff" = imageViewer;

            "application/pdf" = browser;
            "text/html" = browser;
            "x-scheme-handler/http" = browser;
            "x-scheme-handler/https" = browser;
            "x-scheme-handler/about" = browser;
            "x-scheme-handler/unknown" = browser;
            "x-scheme-handler/chrome" = browser;
            "application/x-extension-htm" = browser;
            "application/x-extension-html" = browser;
            "application/x-extension-shtml" = browser;
            "application/xhtml+xml" = browser;
            "application/x-extension-xhtml" = browser;
            "application/x-extension-xht" = browser;

            "video/mp4" = videoPlayer;
            "video/x-msvideo" = videoPlayer;
            "video/x-matroska" = videoPlayer;
            "video/x-flv" = videoPlayer;
            "video/x-ms-wmv" = videoPlayer;
            "video/mpeg" = videoPlayer;
            "video/ogg" = videoPlayer;
            "video/webm" = videoPlayer;
            "video/quicktime" = videoPlayer;
            "video/3gpp" = videoPlayer;
            "video/3gpp2" = videoPlayer;
            "video/x-ms-asf" = videoPlayer;
            "video/x-ogm+ogg" = videoPlayer;
            "video/x-theora+ogg" = videoPlayer;
            "application/ogg" = videoPlayer;

            "text/plain" = editor;
            "text/english" = editor;
            "text/x-makefile" = editor;
            "text/x-c++hdr" = editor;
            "text/x-c++src" = editor;
            "text/x-chdr" = editor;
            "text/x-csrc" = editor;
            "text/x-java" = editor;
            "text/x-moc" = editor;
            "text/x-pascal" = editor;
            "text/x-tcl" = editor;
            "text/x-tex" = editor;
            "application/x-shellscript" = editor;
            "text/x-c" = editor;
            "text/x-c++" = editor;
            "application/xml" = editor;
            "text/xml" = editor;
            "text/csv" = editor;
            "application/json" = editor;

            "image/svg+xml" = vectorEditor;
            "x-scheme-handler/mailto" = mailClient;

            "application/x-bittorrent" = torrent;
            "x-scheme-handler/magnet" = torrent;
          };
          associations.added = {
            "x-scheme-handler/http" = singleton browser;
            "x-scheme-handler/https" = singleton browser;
            "text/html" = singleton browser;
            "image/svg+xml" = singleton vectorEditor;
            "text/csv" = singleton editor;
            "application/json" = singleton editor;
            "x-scheme-handler/chrome" = singleton browser;
          };
        };

        userDirs = {
          enable = true;
          desktop = "${config.home.homeDirectory}";
          documents = "${config.home.homeDirectory}/docs";
          download = "${config.home.homeDirectory}/downloads";
          music = "${config.home.homeDirectory}/media/music";
          pictures = "${config.home.homeDirectory}/media/pictures";
          videos = "${config.home.homeDirectory}/media/videos";
          publicShare = "${config.home.homeDirectory}";
          templates = "${config.home.homeDirectory}";
          projects = "${config.home.homeDirectory}/work";
          extraConfig = {
            XDG_SCREENSHOTS_DIR = "${config.home.homeDirectory}/media/screenshots";
          };
          setSessionVariables = true;
        };
      };
    };
}
