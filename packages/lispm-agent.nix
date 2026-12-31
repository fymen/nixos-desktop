{
  eat,
  fetchzip,
  lib,
  mcp,
  sbcl,
  stdenvNoCC,
  trivialBuild,
}:
let
  fetchComponent = repo: version: hash: fetchzip {
    url = "https://codeload.github.com/LispMachineLab/${repo}/tar.gz/refs/tags/v${version}";
    extension = "tar.gz";
    inherit hash;
  };

  # Keep these versions in sync with LispMachineLab/lispm's components.eld (0.34.0).
  pname = "lispm-agent";
  version = "0.35.0";
  src = fetchComponent pname version "sha256-3Ms/EWJZvEv0Es8JYkncbdd6i03jW3fUmXUZuzls61Q=";
  uiSrc = fetchComponent "lispm-ui" "0.18.0" "sha256-N6QpowJfqKXaQUAmgOI+ByWOvq23ElxCVI0QBAVcWOY=";
  authSrc = fetchComponent "lispm-auth" "0.2.14" "sha256-rS464UJzKUquHagzqhqQnMqTKTuax8L4K4qG7Ayjh5E=";
  kernelVersion = "0.14.0";
  kernelSrc = fetchComponent "lispm-kernel" kernelVersion "sha256-umJQ4XllGAxb2iRTARelfTIrhjhPFVCx3IGaPzMGSzI=";
  # ACP moved out of lispm-agent and is released independently of components.eld.
  acpSrc = fetchzip {
    url = "https://codeload.github.com/LispMachineLab/lispm-acp/tar.gz/efce588a993b21a29b9b330bf0dbc270c499f53d";
    extension = "tar.gz";
    hash = "sha256-VUUAEErga560SItoq3r6v7mwUz+XzpyMr6vwdq8TZD0=";
  };
  kernel = stdenvNoCC.mkDerivation {
    pname = "lispm-kernel";
    version = kernelVersion;
    src = kernelSrc;
    nativeBuildInputs = [sbcl];
    # Keep the Lisp core appended to the SBCL executable intact.
    dontStrip = true;
    dontPatchELF = true;
    preBuild = ''
      export HOME="$TMPDIR"
    '';
    installPhase = ''
      install -Dm755 build/lispm-kernel "$out/bin/lispm-kernel"
    '';
  };
in
trivialBuild {
  inherit pname version src;
  packageRequires = [eat mcp];

  preBuild = ''
    cd lisp
    cp ${uiSrc}/lispm-ui.el ${uiSrc}/src/*/*.el ${authSrc}/*.el ${kernelSrc}/lisp/*.el ${acpSrc}/*.el .
    substituteInPlace lispm-kernel-desktop.el \
      --replace-fail 'defcustom lispm-kernel-desktop-program nil' \
                     'defcustom lispm-kernel-desktop-program "${kernel}/bin/lispm-kernel"'
  '';

  installPhase = ''
    runHook preInstall
    # Agent catalogs and skills live one level above the UI's own resources.
    dir="$out/share/emacs/site-lisp/${pname}"
    install -Dm644 -t "$dir/lisp" *.el *.elc
    cp ${kernelSrc}/lisp/*.eld "$dir/lisp/"
    cp -r ../i18n ../skills "$dir/"
    cp -r ${uiSrc}/{icons,i18n} ${authSrc}/images "$dir/lisp/"
    runHook postInstall
  '';

  meta = {
    description = "Emacs-native LispM coding agents";
    homepage = "https://github.com/LispMachineLab/${pname}";
    license = lib.licenses.agpl3Plus;
  };
}
