{ palette, ramp, accent, light ? false }:
{
  inherit accent;
  inherit (palette) text;
  background = ramp.l18;
  panel = ramp.l22;
  surface = ramp.l27;
  hover = ramp.l32;
  selected = ramp.l39;
  border = ramp.l46;
  outline = ramp.l53;
  focus = ramp.l63;
  gradientStart = ramp.l72;
  link = ramp.l80;
  highlight = ramp.l88;
  onSelected = ramp.l96;
  onAccent = palette.crust;
  secondary = palette.subtext1;
  muted = palette.overlay2;
  disabled = palette.overlay1;
  success = palette.green;
  warning = palette.yellow;
  error = palette.red;
  info = palette.sky;
  notification = palette.pink;
  audio = palette.sapphire;
  destructive = palette.maroon;
  memory = palette.teal;
} // (if light then {
  background = palette.base;
  panel = palette.mantle;
  surface = palette.crust;
  hover = palette.surface0;
  selected = palette.surface1;
  border = palette.surface2;
  outline = palette.overlay2;
  focus = accent;
  gradientStart = palette.blue;
  link = palette.blue;
  highlight = accent;
  onSelected = palette.text;
  onAccent = palette.base;
} else {})
