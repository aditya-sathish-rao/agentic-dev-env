# The user environment, shared by every machine.
#
# darwin specialArgs stop at the darwin modules, so identity, the harness package,
# the configuration name, the crew placement and the link posture have to be handed
# to the home-manager modules again. `config` here is the darwin configuration,
# which is where `crew.targets` and `crew.liveLinks` live; home.nix reads them
# through ordinary arguments instead of importing crew-targets.nix a second time.
{
  config,
  identity,
  piPackage,
  hostName,
  personal,
  ...
}:
{
  home-manager = {
    extraSpecialArgs = {
      inherit
        identity
        piPackage
        hostName
        personal
        ;
      crewTargets = config.crew.targets;
      crewLiveLinks = config.crew.liveLinks;
    };
    useGlobalPkgs = true;
    useUserPackages = true;
    # A file that exists but is not a home-manager link (an old generated
    # ~/.config/git/config, say) is moved aside instead of aborting the whole
    # activation before any link is written.
    backupFileExtension = "hm-bak";
    # A list rather than a bare import, so a host file can add its own home
    # modules with `home-manager.users.<name>.imports`.
    users.${identity.username} = {
      imports = [ ./home.nix ];
    };
  };
}
