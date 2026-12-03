# Serving for hs-decide-1-flash, Hindsight's 0.8B decision model: a
# `POST /v1/systemone` server. It ships inside the model repository, so the
# serving code and the weights the server downloads share one revision.
{
  lib,
  buildPythonPackage,
  fastapi,
  fetchgit,
  huggingface-hub,
  numpy,
  pillow,
  pydantic,
  setuptools,
  torch,
  transformers,
  uvicorn,
}:
let
  inherit (lib.lists) singleton;
  modelRevision = "75ac8fbc27d29b4a10a0dedc84ccfce9e71cc7f7";
in
buildPythonPackage {
  pname = "hindsight-decision";
  version = "0.6.0";
  pyproject = true;

  # Hugging Face's git server refuses partial clones, so no sparse checkout.
  # Without LFS the weights stay small pointer files.
  src = "${
    fetchgit {
      url = "https://huggingface.co/hindsight-ai/hs-decide-1-flash";
      rev = modelRevision;
      hash = "sha256-HvSBw0JVwic6wwDCxAJeUMP7tS9WEPCAcamLD4iPTJ0=";
    }
  }/serving";

  build-system = singleton setuptools;
  # The core package plus its `server` extra, for the Transformers engine.
  dependencies = [
    fastapi
    huggingface-hub
    numpy
    pillow
    pydantic
    torch
    transformers
    uvicorn
  ];

  pythonImportsCheck = singleton "hindsight_decision";

  # The checkpoint to serve with this code: pass it as `--revision`.
  passthru = { inherit modelRevision; };

  meta = {
    description = "Serving for Hindsight's hs-decide-1-flash decision model";
    homepage = "https://huggingface.co/hindsight-ai/hs-decide-1-flash";
    mainProgram = "hindsight-decision";
  };
}
