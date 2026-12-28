{ site, ... }:
{
  programs.git = {
    enable = true;
    settings.user = site.git;

    ignores = [
      "*~"
      "*.swp"
      "*.pyc"
      "*.elc"
      "nohup.out"
      "*.log"
      "*-autoloads.el"
      "dir"
      "*.info"
      ".svn/"
      ".DS_Store"
      "*.iml"
      ".idea/"
      ".direnv/"
      "NEVER-COMMIT"
    ];
  };
}
