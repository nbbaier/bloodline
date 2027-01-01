# Bloodline

Bloodline checks that a machine matches its dotfiles repository.

## Language

**Managed file**:
A file or whole folder that lives in the dotfiles repository and is linked into the home folder by `bloodline.toml`. `add` starts managing a file and `forget` stops.
_Avoid_: Tracked file (that is Git's word), dotfile

**Package list**:
A file in the dotfiles repository that names the packages that should be installed with one tool, one per line.
_Avoid_: Lockfile, manifest, dump

**Drift**:
A difference between a **package list** and what is installed. A package is either _not saved_ (installed but not in the list) or _not installed_ (in the list but not installed).
_Avoid_: Out of sync, mismatch; not used for links, which have their own words such as "replaced"
