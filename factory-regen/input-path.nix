let
  l = builtins.fromJSON (builtins.readFile (builtins.getEnv "FACTORY_REGEN_LOCK"));
  node = l.nodes.${l.root}.inputs.${builtins.getEnv "FACTORY_REGEN_INPUT"};
in
(builtins.fetchTree l.nodes.${node}.locked).outPath
