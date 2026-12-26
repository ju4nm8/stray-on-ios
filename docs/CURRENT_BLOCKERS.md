# Current Rough Edges

**Updated:** 2026-12-26
**Project state:** Practically playable on physical iPhone hardware.

The cat, fur, foliage, water, lighting, and touch gameplay now work in the 3D game. The earlier black cat silhouette and missing foliage were traced to incorrect Metal capability reporting and have been addressed in the current compatibility hooks. The temporal-AA black blocks seen in earlier runs were also addressed in the test 69–70 configuration.

Remaining work is refinement and validation:

1. **Scene-dependent performance:** Recent dense courtyard runs measured roughly 16–27 FPS, while lighter views reached around 50–60 FPS. More scene-specific tuning is needed.
2. **Interaction prompts:** Some `(B)` prompts can appear detached from their intended actors.
3. **Visual differences:** Material and post-processing output still differs from macOS in some views. The current temporal-AA settings avoid the tested black blocks, but do not make every scene artifact-free.
4. **Long-session coverage:** Continue validating extended play, save/load behavior, audio, thermal state, and memory use across more levels and device sessions.

See [Playable Build Status](PLAYABLE_BUILD_STATUS.md) for recent tests 43–70 and the changes that led to this state. Earlier tests 31–41 and their blockers are historical context, not the current project status.
