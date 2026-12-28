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

  # Keep these versions in sync with LispMachineLab/lispm's components.eld (0.32.1).
  pname = "lispm-agent";
  version = "0.32.0";
  src = fetchComponent pname version "sha256-NC5r5+gL7ojbkLdwSvg+0tE3oV13ghM6psDuJw8B+cE=";
  uiSrc = fetchComponent "lispm-ui" "0.16.0" "sha256-94vLS+QIAmRt0pUFfsXNZiz4Zg2FSlksFvb3etYhZr0=";
  kernelVersion = "0.11.2";
  kernelSrc = fetchComponent "lispm-kernel" kernelVersion "sha256-YbvBxfyq5oI2Dn3CZzkf+A/2Czjy6IdWEoBGcGflaSA=";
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
  authDir = "${kernelSrc}/runtime/auth";
in
trivialBuild {
  inherit pname version src;
  packageRequires = [eat mcp];

  preBuild = ''
    cd lisp
    cp ${uiSrc}/*.el ${authDir}/lispm-auth.el ${kernelSrc}/lisp/*.el .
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
    cp -r ${uiSrc}/{icons,i18n} ${authDir}/images "$dir/lisp/"
    runHook postInstall
  '';

  meta = {
    description = "Emacs-native LispM coding agents";
    homepage = "https://github.com/LispMachineLab/${pname}";
    license = lib.licenses.agpl3Plus;
  };
}
