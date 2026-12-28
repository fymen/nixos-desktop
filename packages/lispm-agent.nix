{
  eat,
  fetchzip,
  lib,
  mcp,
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
  kernelSrc = fetchComponent "lispm-kernel" "0.11.2" "sha256-YbvBxfyq5oI2Dn3CZzkf+A/2Czjy6IdWEoBGcGflaSA=";
  authDir = "${kernelSrc}/runtime/auth";
in
trivialBuild {
  inherit pname version src;
  packageRequires = [eat mcp];

  # Build and install from lisp/ with just the Elisp libraries, excluding SBCL.
  preBuild = ''
    cd lisp
    cp ${uiSrc}/*.el ${authDir}/lispm-auth.el \
      ${kernelSrc}/lisp/lispm-{exec,local-http,websocket}.el .
  '';

  installPhase = ''
    runHook preInstall
    # Agent catalogs and skills live one level above the UI's own resources.
    dir="$out/share/emacs/site-lisp/${pname}"
    install -Dm644 -t "$dir/lisp" *.el *.elc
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
