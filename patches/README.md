# Patches

## Active patches

There are exactly **two active patchsets**, each a single `git format-patch`
file authored by Eugene San (eugenesan):

| Patch | Target base | Use |
|---|---|---|
| `rsync-3.5.2-fuzzy-tree.patch` | upstream tag `v3.5.2` (`41bbd895`), also applies to Ubuntu `3.5.2+ds1-2ubuntu0.26.04.1` | Debian/Ubuntu 3.5.2 package and `build/rsync-3.5.2+ds1` |
| `rsync-4.0.0-fuzzy-tree.patch` | upstream `master` (`4da56401`), packaged as `4.0.0+ds1` | upstream pull request and `build/rsync-4.0.0+ds1` |

The patches can be applied with:

```sh
git am -s patches/rsync-3.5.2-fuzzy-tree.patch   # from v3.5.2
git am -s patches/rsync-4.0.0-fuzzy-tree.patch   # from upstream master
```

or with `patch -p1 < patch` when applying to a Debian source tree. Each is one
squashed commit that adds `--fuzzy-tree`, tests and documentation. The
corresponding `rsync/` submodule branches are `3.5.2` and `master`.

## Historical patches

All remaining `*.diff` files in this directory are the earlier stacked
`detect-renamed` / `detect-renamed-lax` / `detect-moved` patchsets (3.0.9,
3.1.1, 3.3.0, 3.4.1 and the first 3.5.2 port). They are reference material
only and must not be applied to the current trees.
