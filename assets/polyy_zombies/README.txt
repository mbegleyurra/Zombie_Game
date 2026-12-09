3D ZOMBIES PACK
by Polyy.AI  -  https://polyy.ai

16 game-ready zombies, fully rigged and animated, in GLB format with PBR textures.
5 animations in every file. Average 11k tris.

WHAT'S IN THE BOX
  rigged/    16 GLB files. Each holds the model, its skeleton, its skin weights and 5 animations.
  previews/  16 GIFs, one turntable per zombie playing Zombie Shamble, named to match the models.

THE ZOMBIES
  zombie_cop.glb               Zombie Cop             1.80 m   11,437 tris
  zombie_overalls.glb          Zombie Overalls        1.25 m    7,809 tris
  zombie_rotten_suit.glb       Zombie Rotten Suit     1.75 m    7,310 tris
  zombie_ragged.glb            Zombie Ragged          1.70 m   11,176 tris
  zombie_bloater.glb           Zombie Bloater         1.75 m    9,483 tris
  zombie_yellow_hoodie.glb     Zombie Yellow Hoodie   1.65 m   19,839 tris
  zombie_green_sweater.glb     Zombie Green Sweater   1.72 m   10,496 tris
  zombie_brute.glb             Zombie Brute           1.95 m   10,477 tris
  zombie_bathrobe.glb          Zombie Bathrobe        1.30 m   18,917 tris
  zombie_office_clerk.glb      Zombie Office Clerk    1.75 m   13,033 tris
  zombie_runner.glb            Zombie Runner          1.80 m    8,126 tris
  zombie_grocer.glb            Zombie Grocer          1.85 m   15,317 tris
  zombie_chef.glb              Zombie Chef            1.85 m    7,584 tris
  zombie_red_dress.glb         Zombie Red Dress       1.65 m    9,650 tris
  zombie_butcher.glb           Zombie Butcher         1.85 m    9,586 tris
  zombie_red_hoodie.glb        Zombie Red Hoodie      1.30 m   12,888 tris

THE ANIMATIONS (in every file, by these names)
  Zombie Idle      5.0 s   loops
  Zombie Shamble   2.0 s   loops   a slow walk
  Zombie Drag      2.0 s   loops   a walk dragging one leg
  Zombie Reach     1.6 s   loops   a walk with the arms out
  Zombie Attack    1.6 s           a swipe that starts and ends on the idle

  All five play in place: the character stays over its origin and your game moves it.
  The walks cover roughly 0.15 to 0.3 metres a second at these sizes, if you want feet that do not slide.

MODEL DETAILS
  - 7,310 to 19,839 triangles per zombie, 11k on average. One mesh and one PBR material per file.
  - Base colour and metallic/roughness textures embedded as PNG, 1024 x 1024 or 1024 x 2048.
  - Plain glTF 2.0 binary. No extensions, no compression, so it opens anywhere glTF does.
  - Y-up, facing +Z, in metres. Feet on the floor at height 0, hips over the origin.
    Heights are listed above and run from 1.25 m to 1.95 m.
  - Humanoid skeleton of 52 bones with Mixamo bone names (mixamorig:Hips, mixamorig:Spine, ...),
    fingers included, so the rigs take Mixamo and other humanoid animations by retargeting.
  - The file rests in the model's own pose (arms held out from the body), not a strict T-pose.

USING THEM
  Godot 4     Drop a .glb into the project. The scene has an AnimationPlayer with the five animations.
              Set Idle, Shamble, Drag and Reach to loop in the import settings.
  Unity       Install glTFast (com.unity.cloud.gltfast) or UniGLTF, then drop a .glb in. For Humanoid
              retargeting, set the rig to Humanoid; the bone names map automatically.
  Unreal 5    Import the .glb with the built-in glTF importer (Interchange). Skeleton, skin and
              animations come in as a Skeletal Mesh with Animation Sequences.
  Blender     File > Import > glTF 2.0. Each animation arrives as an action on the armature.
  three.js    GLTFLoader loads them as they are; play the clips with an AnimationMixer.

LICENSE
  CC0 1.0 Universal. Use them commercially, modify and remix them. No attribution required.
  Please do not resell the unmodified files as your own pack. See LICENSE.txt.

Made with Polyy. Make your own at https://polyy.ai
