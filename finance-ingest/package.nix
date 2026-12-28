{ lib, python3Packages }:
let
  inherit (lib.fileset) toSource unions;
  inherit (lib.lists) singleton;
in
python3Packages.buildPythonApplication {
  pname = "finance-ingest";
  version = "0.1.0";
  pyproject = true;
  # The Python sources only, so editing this file does not change them.
  src = toSource {
    root = ./.;
    fileset = unions [
      ./pyproject.toml
      ./finance_ingest
      ./tests
    ];
  };
  build-system = singleton python3Packages.setuptools;
  dependencies = with python3Packages; [
    aiosmtpd
    dkimpy
    dnspython
    pypdf
  ];
  nativeCheckInputs = singleton python3Packages.pytestCheckHook;
  meta.mainProgram = "finance-ingest-server";
}
