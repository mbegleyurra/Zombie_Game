class_name Interiors2
extends RefCounted
## Realistic room furnishing for the Dead Acres world generator (worldgen2).
##
##   Interiors2.furnish(parent: Node3D, kind: String, room: AABB, doors: Array, seed: int) -> Dictionary
##
## room  = parent-local AABB of the room's free interior (floor at room.position.y).
## doors = parent-local Vector3 door centres lying on the room walls.
## Adds one Node3D wrapper per piece of furniture to `parent` (named by what it is: "Bed_0", "Fridge_0" ...), each holding
## the model (an instanced .glb, or a merged-box model from interiors/prims.gd for furniture no asset pack has) and a
## StaticBody3D "Body" with a BoxShape3D fitted to the model's real bounds (tiny clutter gets no collision).
## Wrapper metas (used by tests/t_interiors2.gd and handy for the baker):
##   "interior_kind": room kind, "piece": catalog key, "solid": bool, "on": name of the piece it stands on,
##   "tucked": name of the table/desk it is tucked under (deliberate overlap), "walkable": rugs.
## Returns {"loot_containers": [{"pos", "yaw", "kind", "table", "node", "size"}],
##          "loot_items": [{"pos", "category", "item", "table"}],
##          "vehicles": [{"pos", "yaw", "heading", "kind", "key", "size", "door"}]}  (all parent-local).
##   container kind = a scripts/world/loot_container.gd KINDS key; table = an item_db.gd loot table name;
##   item category = the item_db.gd item "type" (consumable / medical / ammo / weapon / material / backpack / valuable),
##   item = a concrete item id of that category rolled from the table.
## Containers ARE furniture already placed here (a fridge, a wardrobe, a gun rack): when spawning a loot_container for an
## entry, give it the wrapper "node" as its visual instead of loot_container.gd's own stand-in model.
## Vehicles (garage, fire_station_bay, barn) are NOT instanced: their floor space is reserved and returned in "vehicles"
## for the world generator to spawn drivable cars. pos = footprint centre on the floor; yaw = this library's convention
## (model front +Z, nose direction = (sin yaw, cos yaw), always pointing out through door "door" on doors[0]'s wall);
## heading = yaw + PI = the rotation.y for scripts/vehicles/vehicle.gd (which drives toward -Z); kind = a vehicle.gd
## CAR_H kind ("sedan", "suv", "firetruck", "tractor"); key = catalog key; size = reserved footprint (x width, y height,
## z length, the Kenney model at the drivable scale). The footprint, 0.5 m beside it, 0.3 m behind it and the lane from
## its nose to the door are kept free of furniture.
##
## Doors: doors[0] is treated as the main (exterior) entrance; put it first.
##
## Layout rules: every floor piece is checked against room bounds (wall gap), the ceiling, every other piece (3D boxes),
## a 1.2 m clear zone in front of each door plus an entry corridor 1.0 m wide straight in from every door, 2.5 m deep
## for doors[0] and 2.4 m for the others (in shallow rooms it stops 0.65 m short of the opposite wall), the front
## clearance of each piece (you can open a fridge / sit on a sofa), and a walk-grid flood fill that keeps every door
## connected to every other door and to every container's front with a body-width (0.8 m) walkway. Pieces with a tall
## closed back (sofas, shelves, wardrobes: BACKED) never stand with their back to a door within 0.5 m of its corridor.
## Bedrooms (and fire_bunks) also keep all free floor reachable from the door with a 0.6 m path (the bed never splits
## the room); a tiny bedroom whose bed fits nowhere else may drop the corridors (not the 1.2 m zones) for its bed group
## only (wrapper meta "door_relaxed"). Offices cap desks by floor area (~1 per 9 m2, max 6). Deterministic for
## (kind, room, doors, seed).
##
## Kinds: see KINDS. Round 4 added public_wc (shop/diner/warehouse toilets: cubicles, basins, mirror, hand dryer, bin),
## church_vestry, hardware_store, police_briefing, fire_bunks, townhall_chamber, townhall_records, townhall_reception,
## commercial_kitchen, laundry, staff_room. Run 4 added bookstore (bookcases full of books, book tables, gift display,
## counter), bank_hall (teller counter with a glass screen, queue barriers, loan officers' desks, waiting chairs),
## bank_vault (open vault door, safe-deposit walls), liquor_store (bottle shelves, bottle racks, coolers, counter),
## storeroom (stocked steel shelving, cartons, hand truck: no cash register), kiosk (counter under the serving window),
## machine_shed (tractor bay, plough, harrow, workbench, tool racks, fuel drums, tractor tyres: no stalls / hay) and
## small_bathroom (toilet, basin, shower). Unknown kinds get a generic room.

const Prims = preload("res://tools/worldgen2/interiors/prims.gd")
const _Self = preload("res://tools/worldgen2/interiors.gd")
const ItemDB = preload("res://scripts/world/item_db.gd")

const FK := "res://assets/kenney/furniture-kit/"
const SHOP := "res://assets/kenney/mini-shop/"
const SURV := "res://assets/kenney/survival/"
const GY := "res://assets/kenney/graveyard/"
const CARS := "res://assets/kenney/cars/"
const MINI := "res://assets/kenney/mini/"
const FOOD := "res://assets/kenney/food/"
const RES := "res://assets/kaykit/resources/KayKit_ResourceBits_1.0_FREE/Assets/gltf/"
const GUNS := "res://assets/ithappy_weapons/Meshes/Assets/"
const GUN_MAT := "res://assets/ithappy_weapons/Materials/WeaponsMaterial.tres"

const KINDS := ["apartment_living", "apartment_kitchen", "apartment_bedroom", "apartment_bathroom", "hotel_lobby",
	"hotel_room", "hotel_corridor", "police_office", "police_cells", "police_armory", "police_lobby", "hospital_ward",
	"hospital_er", "hospital_reception", "hospital_pharmacy", "warehouse_floor", "warehouse_office", "gas_shop", "grocery",
	"diner", "church_nave", "farmhouse_living", "farmhouse_kitchen", "farmhouse_bedroom", "barn", "house_living",
	"house_kitchen", "house_bedroom", "garage", "fire_station_bay", "office", "store_generic",
	# round 4: rooms the tester found furnished with the wrong things
	"public_wc", "church_vestry", "hardware_store", "police_briefing", "fire_bunks", "townhall_chamber", "townhall_records",
	"townhall_reception", "commercial_kitchen", "laundry", "staff_room",
	# run 4: shops / rooms the tester found furnished as something else
	"bookstore", "bank_hall", "bank_vault", "liquor_store", "storeroom", "kiosk", "machine_shed", "small_bathroom"]

const C_WHITE := Color(0.93, 0.93, 0.92)
const C_STEEL := Color(0.55, 0.58, 0.6)
const LINEN := Color(0.93, 0.91, 0.86)

## Catalog. m = model, s = uniform scale (Kenney Furniture Kit is modelled at half size -> 2.0), l = wrapper label,
## c = front clearance depth (m) kept free in front of the piece (0 = none), col = collision (default true),
## loot = [container kind, default table], tint = {glb material name: Color}, y = mount height (wall pieces),
## walk = walkable (rugs), access = its front must be reachable (default: true when it is a container).
const CAT := {
	# --- beds & bedroom
	"bed_double": {"m": FK + "bedDouble.glb", "s": 1.8, "l": "Bed", "c": 0.6},
	"bed_single": {"m": FK + "bedSingle.glb", "s": 1.8, "l": "Bed", "c": 0.6},
	"bed_bunk": {"m": FK + "bedBunk.glb", "s": 1.95, "l": "BunkBed", "c": 0.6},
	"bed_hotel": {"m": FK + "bedDouble.glb", "s": 1.8, "l": "Bed", "c": 0.6, "tint": {"carpet": LINEN}},
	"bed_hospital": {"m": FK + "bedSingle.glb", "s": 1.8, "l": "HospitalBed", "c": 0.7,
		"tint": {"carpet": Color(0.74, 0.86, 0.92), "wood": Color(0.86, 0.88, 0.9)}},
	"cot": {"m": FK + "bedSingle.glb", "s": 1.8, "l": "Cot", "c": 0.4,
		"tint": {"carpet": Color(0.36, 0.4, 0.34), "wood": Color(0.45, 0.47, 0.5), "carpetWhite": Color(0.75, 0.75, 0.72)}},
	"nightstand": {"m": FK + "cabinetBedDrawerTable.glb", "s": 2.0, "l": "Nightstand"},
	"nightstand_white": {"m": FK + "cabinetBedDrawerTable.glb", "s": 2.0, "l": "BedsideCabinet", "tint": {"wood": C_WHITE}},
	"wardrobe": {"m": FK + "bookcaseClosedDoors.glb", "s": 2.1, "l": "Wardrobe", "c": 0.7, "loot": ["cupboard", "wild"]},
	"dresser": {"m": FK + "sideTableDrawers.glb", "s": 2.0, "l": "Dresser", "c": 0.6, "loot": ["cupboard", "wild"]},
	"lamp_table": {"m": FK + "lampRoundTable.glb", "s": 1.5, "l": "Lamp", "col": false},
	"lamp_floor": {"m": FK + "lampSquareFloor.glb", "s": 2.0, "l": "FloorLamp"},
	# --- living
	"sofa": {"m": FK + "loungeSofa.glb", "s": 2.0, "l": "Sofa", "c": 0.5},
	"sofa_blue": {"m": FK + "loungeDesignSofa.glb", "s": 2.0, "l": "Sofa", "c": 0.5},
	"armchair": {"m": FK + "loungeChair.glb", "s": 2.0, "l": "Armchair", "c": 0.4},
	"armchair_blue": {"m": FK + "loungeDesignChair.glb", "s": 2.0, "l": "Armchair", "c": 0.4},
	"coffee_table": {"m": FK + "tableCoffee.glb", "s": 2.0, "l": "CoffeeTable"},
	"coffee_table_glass": {"m": FK + "tableCoffeeGlass.glb", "s": 2.0, "l": "CoffeeTable"},
	"tv_cabinet": {"m": FK + "cabinetTelevisionDoors.glb", "s": 2.0, "l": "TVCabinet", "c": 0.4},
	"tv": {"m": FK + "televisionModern.glb", "s": 1.6, "l": "TV", "col": false},
	"tv_vintage": {"m": FK + "televisionVintage.glb", "s": 1.8, "l": "TV"},
	"bookcase": {"m": FK + "bookcaseOpen.glb", "s": 2.0, "l": "Bookcase", "c": 0.4},
	"bookcase_wide": {"m": FK + "bookcaseClosedWide.glb", "s": 2.0, "l": "Bookcase", "c": 0.4},
	"side_table": {"m": FK + "sideTable.glb", "s": 2.0, "l": "SideTable"},
	"plant": {"m": FK + "pottedPlant.glb", "s": 2.0, "l": "Plant"},
	"coat_rack": {"m": FK + "coatRackStanding.glb", "s": 2.0, "l": "CoatRack"},
	"rug": {"m": FK + "rugRectangle.glb", "s": 2.0, "l": "Rug", "col": false, "walk": true},
	"rug_round": {"m": FK + "rugRound.glb", "s": 2.0, "l": "Rug", "col": false, "walk": true},
	"doormat": {"m": FK + "rugDoormat.glb", "s": 2.0, "l": "Doormat", "col": false, "walk": true},
	"trash": {"m": FK + "trashcan.glb", "s": 1.5, "l": "TrashCan"},
	"radio": {"m": FK + "radio.glb", "s": 1.5, "l": "Radio", "col": false},
	"books": {"m": FK + "books.glb", "s": 2.0, "l": "Books", "col": false},
	"speaker": {"m": FK + "speaker.glb", "s": 2.0, "l": "Speaker"},
	# --- dining / office
	"table": {"m": FK + "table.glb", "s": 2.2, "l": "DiningTable"},
	"table_rustic": {"m": FK + "tableCross.glb", "s": 2.2, "l": "DiningTable"},
	"table_cloth": {"m": FK + "tableCloth.glb", "s": 2.2, "l": "DiningTable"},
	"chair": {"m": FK + "chair.glb", "s": 2.0, "l": "Chair"},
	"chair_cushion": {"m": FK + "chairCushion.glb", "s": 2.0, "l": "Chair"},
	"chair_modern": {"m": FK + "chairModernCushion.glb", "s": 2.0, "l": "Chair"},
	"desk": {"m": FK + "desk.glb", "s": 2.0, "l": "Desk", "c": 0.8},
	"desk_steel": {"m": FK + "desk.glb", "s": 2.0, "l": "Desk", "c": 0.8, "tint": {"wood": Color(0.6, 0.62, 0.64)}},
	"office_chair": {"m": FK + "chairDesk.glb", "s": 2.0, "l": "OfficeChair"},
	"computer": {"m": FK + "computerScreen.glb", "s": 1.4, "l": "Monitor", "col": false},
	"keyboard": {"m": FK + "computerKeyboard.glb", "s": 1.6, "l": "Keyboard", "col": false},
	"laptop": {"m": FK + "laptop.glb", "s": 1.4, "l": "Laptop", "col": false},
	"bench": {"m": FK + "bench.glb", "s": 2.0, "l": "Bench", "c": 0.5},
	"bench_cushion": {"m": FK + "benchCushion.glb", "s": 2.0, "l": "Bench", "c": 0.5},
	# --- kitchen
	"counter": {"m": FK + "kitchenCabinet.glb", "s": 2.0, "l": "KitchenCounter", "c": 0.7},
	"counter_drawer": {"m": FK + "kitchenCabinetDrawer.glb", "s": 2.0, "l": "KitchenCounter", "c": 0.7},
	"counter_cupboard": {"m": FK + "kitchenCabinet.glb", "s": 2.0, "l": "KitchenCupboard", "c": 0.7, "loot": ["cupboard", "gas_station"]},
	"sink": {"m": FK + "kitchenSink.glb", "s": 2.0, "l": "KitchenSink", "c": 0.7},
	"stove": {"m": FK + "kitchenStove.glb", "s": 2.0, "l": "Stove", "c": 0.8},
	"stove_electric": {"m": FK + "kitchenStoveElectric.glb", "s": 2.0, "l": "Stove", "c": 0.8},
	"fridge": {"m": FK + "kitchenFridge.glb", "s": 2.0, "l": "Fridge", "c": 0.8, "loot": ["fridge", "gas_station"]},
	"fridge_large": {"m": FK + "kitchenFridgeLarge.glb", "s": 2.0, "l": "Fridge", "c": 0.8, "loot": ["fridge", "gas_station"]},
	"wall_cabinet": {"m": FK + "kitchenCabinetUpper.glb", "s": 2.0, "l": "WallCabinet", "y": 1.42},
	"wall_cabinet_d": {"m": FK + "kitchenCabinetUpperDouble.glb", "s": 2.0, "l": "WallCabinet", "y": 1.42},
	"hood": {"m": FK + "hoodModern.glb", "s": 2.0, "l": "CookerHood", "y": 1.5},
	"microwave": {"m": FK + "kitchenMicrowave.glb", "s": 2.0, "l": "Microwave", "col": false},
	"toaster": {"m": FK + "toaster.glb", "s": 2.0, "l": "Toaster", "col": false},
	"coffee_machine": {"m": FK + "kitchenCoffeeMachine.glb", "s": 2.0, "l": "CoffeeMachine", "col": false},
	"blender": {"m": FK + "kitchenBlender.glb", "s": 2.0, "l": "Blender", "col": false},
	"bar": {"m": FK + "kitchenBar.glb", "s": 2.4, "l": "Counter"},
	"bar_end": {"m": FK + "kitchenBarEnd.glb", "s": 2.4, "l": "Counter"},
	"stool": {"m": FK + "stoolBar.glb", "s": 2.0, "l": "BarStool"},
	# --- bathroom / laundry
	"toilet": {"m": FK + "toilet.glb", "s": 1.7, "l": "Toilet", "c": 0.55},
	"toilet_steel": {"m": FK + "toiletSquare.glb", "s": 1.7, "l": "Toilet", "c": 0.5,
		"tint": {"carpetWhite": Color(0.7, 0.72, 0.74), "metalLight": Color(0.7, 0.72, 0.74), "_defaultMat": Color(0.7, 0.72, 0.74)}},
	"vanity": {"m": FK + "bathroomSinkSquare.glb", "s": 2.0, "l": "BathroomSink", "c": 0.6, "loot": ["med_cabinet", "hospital"]},
	"vanity_plain": {"m": FK + "bathroomSinkSquare.glb", "s": 2.0, "l": "BathroomSink", "c": 0.5},
	"mirror": {"m": FK + "bathroomMirror.glb", "s": 2.0, "l": "Mirror", "col": false, "y": 1.2},
	"bathtub": {"m": FK + "bathtub.glb", "s": 1.5, "l": "Bathtub", "c": 0.6},
	"shower": {"m": FK + "shower.glb", "s": 1.75, "l": "Shower", "c": 0.6},
	"washer": {"m": FK + "washer.glb", "s": 2.0, "l": "WashingMachine", "c": 0.6},
	"washer_dryer": {"m": FK + "washerDryerStacked.glb", "s": 2.0, "l": "WasherDryer", "c": 0.6},
	# --- shop
	"gondola_boxes": {"m": SHOP + "shelf-boxes.glb", "s": 2.0, "l": "ShelfUnit", "c": 0.5, "loot": ["shelf", "gas_station"]},
	"gondola_bags": {"m": SHOP + "shelf-bags.glb", "s": 2.0, "l": "ShelfUnit", "c": 0.5, "loot": ["shelf", "gas_station"]},
	"wall_shelf": {"m": SHOP + "shelf-end.glb", "s": 2.0, "l": "WallShelf", "c": 0.8, "loot": ["shelf", "gas_station"]},
	"cooler": {"m": SHOP + "freezers-standing.glb", "s": 2.0, "l": "DrinksCooler", "c": 0.9, "loot": ["fridge", "gas_station"]},
	"chest_freezer": {"m": SHOP + "freezer.glb", "s": 2.0, "l": "ChestFreezer", "c": 0.6, "loot": ["fridge", "gas_station"]},
	"checkout": {"m": SHOP + "cash-register.glb", "s": 1.6, "l": "Checkout", "c": 0.7, "loot": ["register", "gas_station"]},
	"produce": {"m": SHOP + "display-fruit.glb", "s": 2.0, "l": "ProduceStand", "c": 0.5},
	"bread_stand": {"m": SHOP + "display-bread.glb", "s": 2.0, "l": "BreadDisplay", "c": 0.5},
	"can_display": {"m": SHOP + "display-cans.glb", "s": 1.6, "l": "CanDisplay", "c": 0.5},
	"cart": {"m": SHOP + "shopping-cart.glb", "s": 2.5, "l": "ShoppingCart"},
	"basket": {"m": SHOP + "shopping-basket.glb", "s": 1.6, "l": "Basket", "col": false},
	"hand_truck": {"m": SHOP + "hand-truck.glb", "s": 2.2, "l": "HandTruck"},
	# --- church / farm / garage
	"altar": {"m": GY + "altar-wood.glb", "s": 1.8, "l": "Altar", "c": 0.8, "loot": ["altar_chest", "church"]},
	"cross": {"p": "wall_cross", "l": "Cross", "y": 1.15, "col": false},
	"candles": {"m": GY + "candle-multiple.glb", "s": 1.4, "l": "Candles", "col": false},
	"candle_stand": {"p": "candle_stand", "l": "CandleStand"},
	"hay": {"m": GY + "hay-bale.glb", "s": 1.5, "l": "HayBale"},
	"hay_b": {"m": GY + "hay-bale-bundled.glb", "s": 1.5, "l": "HayBale"},
	"workbench": {"m": SURV + "workbench.glb", "s": 3.0, "l": "Workbench", "c": 0.8},
	"barrel_wood": {"m": SURV + "barrel.glb", "s": 3.0, "l": "Barrel"},
	"bucket": {"m": SURV + "bucket.glb", "s": 2.0, "l": "Bucket", "col": false},
	"crate": {"m": SURV + "box-large.glb", "s": 2.4, "l": "Crate", "c": 0.5, "loot": ["crate", "barn"]},
	"crate_small": {"m": SURV + "box.glb", "s": 2.2, "l": "Crate"},
	"box": {"m": FK + "cardboardBoxClosed.glb", "s": 2.0, "l": "CardboardBox"},
	"box_open": {"m": FK + "cardboardBoxOpen.glb", "s": 2.0, "l": "CardboardBox"},
	"box_s": {"m": FK + "cardboardBoxClosed.glb", "s": 1.5, "l": "CardboardBox"},
	"box_open_s": {"m": FK + "cardboardBoxOpen.glb", "s": 1.5, "l": "CardboardBox"},
	"carton_big": {"m": FK + "cardboardBoxClosed.glb", "s": 3.0, "l": "Carton"},
	# KayKit Resource Bits are modelled with a 1.55 m pallet: 0.7 gives a 1.1 x 1.05 m (EUR-like) pallet
	"pallet": {"m": RES + "Pallet_Wood.gltf", "s": 0.7, "l": "Pallet"},
	"pallet_tarp": {"m": RES + "Pallet_Wood_Covered_A.gltf", "s": 0.63, "l": "CoveredPallet"},
	"load_bricks": {"m": RES + "Stone_Bricks_Stack_Large.gltf", "s": 0.66, "l": "BrickStack"},
	"load_planks": {"m": RES + "Wood_Planks_Stack_Large.gltf", "s": 0.64, "l": "PlankStack"},
	"load_textiles": {"m": RES + "Textiles_Stack_Large.gltf", "s": 0.64, "l": "FabricRolls"},
	"fuel_pallet": {"m": RES + "Fuel_A_Barrels.gltf", "s": 0.72, "l": "DrumPallet"},
	"fuel_drum": {"m": RES + "Fuel_A_Barrel.gltf", "s": 0.85, "l": "FuelDrum"},
	"fuel_drum_b": {"m": RES + "Fuel_B_Barrel.gltf", "s": 0.85, "l": "FuelDrum"},
	"jerrycan": {"m": RES + "Fuel_A_Jerrycan.gltf", "s": 0.6, "l": "Jerrycan", "col": false},
	"planks": {"m": RES + "Wood_Planks_Stack_Medium.gltf", "s": 0.64, "l": "PlankStack"},
	"carton_rack": {"m": FK + "cardboardBoxClosed.glb", "s": 2.4, "l": "Carton"},
	"tire": {"m": CARS + "debris-tire.glb", "s": 1.1, "l": "Tire"},
	"wheelchair": {"m": MINI + "wheelchair.glb", "s": 1.6, "l": "Wheelchair"},
	"defib": {"m": MINI + "aid-defibrillator-red.glb", "s": 1.3, "l": "Defibrillator", "col": false},
	"luggage": {"m": MINI + "item-luggage-upright.glb", "s": 2.2, "l": "Suitcase", "col": false},
	"tool_axe": {"m": SURV + "tool-axe.glb", "s": 3.0, "l": "Axe", "col": false},
	"tool_hammer": {"m": SURV + "tool-hammer.glb", "s": 2.5, "l": "Hammer", "col": false},
	"tool_shovel": {"m": SURV + "tool-shovel.glb", "s": 3.4, "l": "Shovel", "col": false},
	"tool_pickaxe": {"m": SURV + "tool-pickaxe.glb", "s": 3.0, "l": "Pickaxe", "col": false},
	"tool_hoe": {"m": SURV + "tool-hoe.glb", "s": 3.6, "l": "Hoe", "col": false},
	# --- vehicles (scale matches scripts/world/kenney_dressing.gd CAR_H so they match the drivable cars)
	"car": {"m": CARS + "sedan.glb", "s": 1.45 / 1.3, "l": "Car", "c": 0.0},
	"car_suv": {"m": CARS + "suv.glb", "s": 1.75 / 1.3, "l": "Car", "c": 0.0},
	"firetruck": {"m": CARS + "firetruck.glb", "s": 3.1 / 1.7, "l": "FireTruck", "c": 0.0},
	"tractor": {"m": CARS + "tractor.glb", "s": 1.5 * 2.0 / 2.403, "l": "Tractor", "c": 0.0},
	# --- primitive-built (interiors/prims.gd)
	"pew": {"p": "pew", "l": "Pew", "c": 0.0},
	"booth": {"p": "booth_bench", "l": "BoothBench"},
	"diner_table": {"p": "diner_table", "l": "DinerTable"},
	"rack": {"p": "pallet_rack", "l": "PalletRack"},
	"lockers": {"p": "locker_bank", "l": "Lockers", "c": 0.7, "loot": ["locker", "police"]},
	"lockers_red": {"p": "locker_bank_red", "l": "GearLockers", "c": 0.7, "loot": ["locker", "warehouse"]},
	"gun_cabinet": {"p": "gun_cabinet", "l": "GunCabinet", "c": 0.7, "loot": ["locker", "police"]},
	"evidence_cabinet": {"p": "evidence_cabinet", "l": "EvidenceLocker", "c": 0.7, "loot": ["evidence_locker", "police"]},
	"file_cabinet": {"p": "file_cabinet", "l": "FilingCabinet", "c": 0.6, "loot": ["cupboard", "wild"]},
	"med_cabinet": {"p": "med_cabinet", "l": "MedicalCabinet", "c": 0.7, "loot": ["med_cabinet", "hospital"]},
	"gun_rack": {"p": "gun_rack", "l": "GunRack", "c": 0.7, "loot": ["weapon_rack", "police"]},
	"cell_bars": {"p": "cell_bars", "l": "CellBars"},
	"curtain": {"p": "curtain", "l": "PrivacyCurtain", "col": false},
	"iv_stand": {"p": "iv_stand", "l": "IVStand"},
	"stall": {"p": "stall_partition", "l": "StallPartition"},
	"pegboard": {"p": "pegboard", "l": "ToolRack", "y": 1.0, "col": false},
	"tool_chest": {"p": "tool_chest", "l": "ToolChest", "c": 0.7, "loot": ["toolbox", "warehouse"]},
	"steel_shelf": {"p": "steel_shelf", "l": "MetalShelving", "c": 0.6, "loot": ["shelf", "warehouse"]},
	"partition": {"p": "partition", "l": "PartitionWall"},
	"lectern": {"p": "lectern", "l": "Lectern"},
	"donation_box": {"p": "donation_box", "l": "DonationBox", "c": 0.5, "loot": ["donation_box", "church"]},
	"notice_board": {"p": "notice_board", "l": "NoticeBoard", "y": 1.0, "col": false},
	"hose_rack": {"p": "hose_rack", "l": "HoseReel", "y": 1.1},
	"ammo_crate": {"p": "ammo_crate", "l": "AmmoCrate", "c": 0.5, "loot": ["crate", "police"]},
	"crash_cart": {"m": FK + "sideTableDrawers.glb", "s": 1.6, "l": "CrashCart", "c": 0.6, "tint": {"wood": Color(0.8, 0.2, 0.18)},
		"loot": ["med_cabinet", "hospital"]},
	# --- round 4 kinds: public WC, vestry, hardware store, briefing, bunks, town hall, commercial kitchen, laundry
	"wc_panel": {"p": "wc_panel", "l": "CubiclePanel"},
	"hand_dryer": {"p": "hand_dryer", "l": "HandDryer", "y": 1.05, "col": false},
	"towel_dispenser": {"p": "towel_dispenser", "l": "TowelDispenser", "y": 1.15, "col": false},
	"whiteboard": {"p": "whiteboard", "l": "Whiteboard", "y": 0.85, "col": false},
	"projector": {"p": "projector", "l": "Projector", "col": false},
	"podium": {"p": "podium", "l": "Podium", "c": 0.5},
	"tool_wall": {"p": "slatwall", "l": "ToolWall", "c": 0.8, "back": true},
	"paint_can": {"p": "paint_can", "l": "PaintCan", "col": false},
	"toolbox_s": {"p": "toolbox_small", "l": "Toolbox", "col": false},
	"rope_coil": {"p": "rope_coil", "l": "Rope", "col": false},
	"lumber_rack": {"p": "lumber_rack", "l": "LumberRack", "c": 0.9},
	"ladders": {"p": "ladder_display", "l": "LadderDisplay", "c": 0.5},
	"flag": {"p": "flag_stand", "l": "Flag"},
	"council_table": {"p": "council_table", "l": "CouncilTable"},
	"binders": {"p": "binders", "l": "Binders", "col": false},
	"file_box": {"p": "file_box", "l": "FileBox", "col": false},
	"prep_table": {"p": "prep_table", "l": "PrepTable", "c": 0.8},
	"range": {"p": "commercial_range", "l": "Range", "c": 0.9},
	"canopy_hood": {"p": "canopy_hood", "l": "CanopyHood", "y": 1.95, "col": false},
	"reach_in": {"p": "reach_in", "l": "ReachInFridge", "c": 0.9, "loot": ["fridge", "gas_station"]},
	"reach_in_freezer": {"p": "reach_in_freezer", "l": "ReachInFreezer", "c": 0.9, "loot": ["fridge", "gas_station"]},
	"steel_sink": {"p": "steel_sink", "l": "SteelSink", "c": 0.7},
	"folding_table": {"p": "folding_table", "l": "FoldingTable", "c": 0.7},
	"laundry_cart": {"p": "laundry_cart", "l": "LaundryCart"},
	"laundry_basket": {"p": "laundry_basket", "l": "LaundryBasket", "col": false},
	"linen_stack": {"p": "linen_stack", "l": "Linen", "col": false},
	"footlocker": {"p": "footlocker", "l": "Footlocker", "c": 0.45, "loot": ["crate", "warehouse"]},
	"kettle": {"p": "kettle", "l": "Kettle", "col": false},
	"vestment_rack": {"p": "vestment_rack", "l": "VestmentRack", "c": 0.6},
	"dryer": {"m": FK + "dryer.glb", "s": 2.0, "l": "Dryer", "c": 0.6},
	"robe_wardrobe": {"m": FK + "bookcaseClosedDoors.glb", "s": 2.1, "l": "RobeCupboard", "c": 0.7, "loot": ["cupboard", "church"],
		"tint": {"wood": Color(0.36, 0.23, 0.14)}, "back": true},
	"vestry_chest": {"m": SURV + "chest.glb", "s": 2.4, "l": "CandleChest", "c": 0.5, "loot": ["altar_chest", "church"]},
	"pot": {"m": FOOD + "pot.glb", "s": 0.4, "l": "Pot", "col": false},
	"pan": {"m": FOOD + "pan.glb", "s": 0.4, "l": "Pan", "col": false},
	"bucket_s": {"m": SURV + "bucket.glb", "s": 1.4, "l": "Bucket", "col": false},
	"archive_shelf": {"p": "archive_shelf", "l": "ArchiveShelf", "c": 0.6, "loot": ["shelf", "wild"]},
	"cross_small": {"p": "wall_cross_s", "l": "Cross", "y": 1.2, "col": false},
	# --- run 4 kinds: bookstore, bank, liquor store, storeroom, machine shed
	"teller_counter": {"p": "teller_counter", "l": "TellerCounter"},
	"queue_line": {"p": "queue_line", "l": "QueueBarrier"},
	"vault_door": {"p": "vault_door", "l": "VaultDoor"},
	"deposit_boxes": {"p": "deposit_boxes", "l": "DepositBoxes", "c": 0.7, "loot": ["locker", "wild"], "back": true},
	"bottle_shelf": {"p": "bottle_shelf", "l": "BottleShelf", "c": 0.8, "loot": ["shelf", "gas_station"], "back": true},
	"bottle_gondola": {"p": "bottle_gondola", "l": "BottleRack", "c": 0.0},
	"gift_table": {"p": "gift_table", "l": "GiftDisplay", "c": 0.0},
	"book_table": {"p": "book_table", "l": "BookTable", "c": 0.0},
	"plough": {"p": "plough", "l": "Plough"},
	"harrow": {"p": "harrow", "l": "DiscHarrow"},
	"farm_tool_rack": {"p": "farm_tool_rack", "l": "ToolRack", "c": 0.6},
	"tire_big": {"m": CARS + "debris-tire.glb", "s": 2.3, "l": "TractorTyre"},
}

## Pieces with a tall closed back: they may not stand with the back towards a door anywhere near its entry corridor
## (you would walk in and face the back of a sofa / shelf). Catalog entries can also opt in with "back": true.
const BACKED := ["sofa", "sofa_blue", "armchair", "armchair_blue", "bench", "bench_cushion", "booth", "tv_cabinet", "bookcase",
	"bookcase_wide", "wardrobe", "wall_shelf", "steel_shelf", "cooler", "lockers", "lockers_red", "gun_cabinet",
	"evidence_cabinet", "file_cabinet", "med_cabinet", "fridge", "fridge_large", "reach_in", "reach_in_freezer"]

## Vehicle catalog key -> scripts/vehicles/vehicle.gd kind (the world generator spawns the drivable car).
const VEHICLE_KINDS := {"car": "sedan", "car_suv": "suv", "firetruck": "firetruck", "tractor": "tractor"}

static var _aabb_cache: Dictionary = {}
static var _size_cache: Dictionary = {}
static var _tint_cache: Dictionary = {}


# ======================================================================================================== public API

static func furnish(parent: Node3D, kind: String, room: AABB, doors: Array, seed: int) -> Dictionary:
	var p := Plan.new()
	p.setup(parent, kind, room, doors, seed)
	match kind:
		"apartment_living", "house_living":
			_living(p, false)
		"farmhouse_living":
			_living(p, true)
		"apartment_kitchen", "house_kitchen":
			_kitchen(p, false)
		"farmhouse_kitchen":
			_kitchen(p, true)
		"apartment_bedroom", "house_bedroom":
			_bedroom(p, false)
		"farmhouse_bedroom":
			_bedroom(p, true)
		"apartment_bathroom":
			_bathroom(p)
		"hotel_lobby":
			_hotel_lobby(p)
		"hotel_room":
			_hotel_room(p)
		"hotel_corridor":
			_corridor(p)
		"police_office":
			_office(p, "police")
		"office":
			_office(p, "wild")
		"warehouse_office":
			_office(p, "warehouse")
		"police_cells":
			_police_cells(p)
		"police_armory":
			_armory(p)
		"police_lobby":
			_front_desk_lobby(p, "police")
		"hospital_reception":
			_front_desk_lobby(p, "hospital")
		"hospital_ward":
			_ward(p, false)
		"hospital_er":
			_ward(p, true)
		"hospital_pharmacy":
			_pharmacy(p)
		"warehouse_floor":
			_warehouse(p)
		"gas_shop":
			_shop(p, "gas")
		"grocery":
			_shop(p, "grocery")
		"store_generic":
			_shop(p, "generic")
		"diner":
			_diner(p)
		"church_nave":
			_church(p)
		"barn":
			_barn(p)
		"garage":
			_garage(p, false)
		"fire_station_bay":
			_garage(p, true)
		"public_wc":
			_public_wc(p)
		"church_vestry":
			_vestry(p)
		"hardware_store":
			_hardware(p)
		"police_briefing":
			_briefing(p)
		"fire_bunks":
			_bunks(p)
		"townhall_chamber":
			_chamber(p)
		"townhall_records":
			_records(p)
		"townhall_reception":
			_front_desk_lobby(p, "townhall")
		"commercial_kitchen":
			_commercial_kitchen(p)
		"laundry":
			_laundry(p)
		"staff_room":
			_staff_room(p)
		"bookstore":
			_bookstore(p)
		"bank_hall":
			_bank_hall(p)
		"bank_vault":
			_bank_vault(p)
		"liquor_store":
			_liquor_store(p)
		"storeroom":
			_storeroom(p)
		"kiosk":
			_kiosk(p)
		"machine_shed":
			_machine_shed(p)
		"small_bathroom":
			_small_bathroom(p)
		_:
			_generic(p)
	_dress_shelves(p)
	p.finish()
	return {"loot_containers": p.containers, "loot_items": p.items, "vehicles": p.vehicles}


## Shelf board tops (m above the floor, at the catalog scale) measured from the models' upward faces
## (tools/worldgen2/interiors/shelf_probe.gd). Books are added inside the piece (no extra collision).
const SHELF_TOPS := {"bookcase": [0.26, 0.74, 1.22], "bookcase_wide": [0.14, 0.62, 1.1]}


static func _dress_shelves(p: Plan) -> void:
	var bsz := spec_size("books")
	for w in p.created.duplicate():
		var key: String = w.get_meta("piece", "")
		if not SHELF_TOPS.has(key):
			continue
		var sz: Vector3 = w.get_meta("size")
		var inner := sz.x - 0.12
		var shop := p.kind == "bookstore"      # a book shop's shelves are full
		var n_per := maxi(1, int(inner / (bsz.x + (0.005 if shop else 0.04))))
		var i := 0
		for y in SHELF_TOPS[key]:
			for k in n_per:
				if p.rng.randf() < (0.04 if shop else 0.3):
					continue
				var m := make_model("books")
				m.name = "Books_%d" % i
				i += 1
				var x := -inner * 0.5 + (k + 0.5) * inner / n_per + p.rng.randf_range(-0.03, 0.03)
				m.position = Vector3(x, float(y), -sz.z * 0.5 + bsz.z * 0.5 + 0.06)
				w.add_child(m)


static func supported_kinds() -> Array:
	return KINDS.duplicate()


## Frees the cached prim templates (call once when a bake/test is done to avoid "leaked at exit" noise).
static func clear_cache() -> void:
	for k in _prim_cache:
		var n: Node = _prim_cache[k]
		if is_instance_valid(n):
			n.free()
	_prim_cache.clear()


# ======================================================================================================== models

## Bounds of a model file in its own space (cached; one instantiate per path).
static func model_aabb(path: String) -> AABB:
	if _aabb_cache.has(path):
		return _aabb_cache[path]
	var bb := AABB()
	var ps := load(path) as PackedScene
	if ps != null:
		var inst := ps.instantiate()
		var acc: Array = [null]
		_bounds(inst, Transform3D.IDENTITY, acc)
		if acc[0] != null:
			bb = acc[0]
		inst.free()
	_aabb_cache[path] = bb
	return bb


static func _bounds(n: Node, xf: Transform3D, acc: Array) -> void:
	var t := xf
	if n is Node3D:
		t = xf * (n as Node3D).transform
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		var b: AABB = t * (n as MeshInstance3D).mesh.get_aabb()
		acc[0] = b if acc[0] == null else (acc[0] as AABB).merge(b)
	for c in n.get_children():
		_bounds(c, t, acc)


## Builds the normalised visual for a spec: bottom y = 0, centred x/z, front +Z. meta "size".
static func make_model(key: String, args: Array = []) -> Node3D:
	var spec: Dictionary = CAT[key]
	if spec.has("p"):
		var pn := _make_prim(str(spec["p"]), args)
		if pn != null:
			pn.name = "ModelRoot"
		return pn
	var path: String = spec["m"]
	var ps := load(path) as PackedScene
	if ps == null:
		return null
	var inst := ps.instantiate() as Node3D
	var bb := model_aabb(path)
	var s: float = float(spec.get("s", 1.0))
	inst.scale = Vector3.ONE * s
	inst.position = Vector3(-bb.get_center().x * s, -bb.position.y * s, -bb.get_center().z * s)
	inst.name = "Model"
	if spec.has("tint"):
		_apply_tint(inst, spec["tint"])
	_unshine(inst)
	var holder := Node3D.new()
	holder.name = "ModelRoot"
	holder.add_child(inst)
	holder.set_meta("size", bb.size * s)
	return holder


## Pack materials with a metallic value (Kenney "carpetBlue" is metallic 0.5) pick up the outdoor sky as a blue sheen
## indoors under gl_compatibility: give those surfaces a non-metal copy (shared per source material).
static var _unshine_cache: Dictionary = {}


static func _unshine(n: Node) -> void:
	if n is MeshInstance3D:
		var mi := n as MeshInstance3D
		if mi.mesh != null:
			for i in mi.mesh.get_surface_count():
				var cur: Material = mi.get_surface_override_material(i)
				var m: Material = cur if cur != null else mi.mesh.surface_get_material(i)
				if m is BaseMaterial3D and (m as BaseMaterial3D).metallic > Prims.MAX_METALLIC:
					var c: BaseMaterial3D = _unshine_cache.get(m)
					if c == null:
						c = (m as BaseMaterial3D).duplicate() as BaseMaterial3D
						c.metallic = 0.0
						c.roughness = maxf(c.roughness, Prims.MIN_METAL_ROUGHNESS)
						_unshine_cache[m] = c
					mi.set_surface_override_material(i, c)
	for ch in n.get_children():
		_unshine(ch)


static func _apply_tint(n: Node, tint: Dictionary) -> void:
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		var mi := n as MeshInstance3D
		for i in mi.mesh.get_surface_count():
			var m := mi.mesh.surface_get_material(i)
			if m == null or not tint.has(m.resource_name):
				continue
			var key := "%d:%s" % [m.get_instance_id(), str(tint[m.resource_name])]
			var nm: Material = _tint_cache.get(key)
			if nm == null:
				nm = m.duplicate()
				if nm is BaseMaterial3D:
					(nm as BaseMaterial3D).albedo_color = tint[m.resource_name]
				_tint_cache[key] = nm
			mi.set_surface_override_material(i, nm)
	for c in n.get_children():
		_apply_tint(c, tint)


static var _prim_cache: Dictionary = {}


## Prims are cached per (name, args): later instances are duplicates sharing the same ArrayMesh resources, which
## keeps baked scenes small (one mesh sub-resource per distinct prim instead of one per piece).
static func _make_prim(name: String, args: Array) -> Node3D:
	var key := name + str(args)
	var tpl: Node3D = _prim_cache.get(key)
	if tpl == null or not is_instance_valid(tpl):
		tpl = _build_prim(name, args)
		if tpl == null:
			return null
		_prim_cache[key] = tpl
	var n := tpl.duplicate() as Node3D
	for m in tpl.get_meta_list():
		n.set_meta(m, tpl.get_meta(m))
	return n


static func _build_prim(name: String, args: Array) -> Node3D:
	var a := args
	match name:
		"pew":
			return Prims.pew(float(a[0]) if a.size() > 0 else 3.0)
		"booth_bench":
			return Prims.booth_bench(float(a[0]) if a.size() > 0 else 1.2)
		"diner_table":
			return Prims.diner_table(float(a[0]) if a.size() > 0 else 1.1, float(a[1]) if a.size() > 1 else 0.7)
		"pallet_rack":
			return Prims.pallet_rack(int(a[0]), int(a[1]), float(a[2]))
		"locker_bank":
			return Prims.locker_bank(int(a[0]) if a.size() > 0 else 4, "locker")
		"locker_bank_red":
			return Prims.locker_bank(int(a[0]) if a.size() > 0 else 4, "locker_red")
		"gun_cabinet":
			return Prims.steel_cabinet(0.9, 1.85, 0.5, "steel_dark")
		"evidence_cabinet":
			return Prims.steel_cabinet(0.9, 1.85, 0.5, "steel_grey")
		"file_cabinet":
			return Prims.steel_cabinet(0.8, 1.6, 0.48, "steel_grey")
		"med_cabinet":
			return Prims.med_cabinet(0.9, 1.85, 0.45)
		"gun_rack":
			return _gun_rack(int(a[0]) if a.size() > 0 else 5)
		"cell_bars":
			return Prims.cell_bars(float(a[0]), float(a[1]), float(a[2]), float(a[3]))
		"curtain":
			return Prims.curtain(float(a[0]) if a.size() > 0 else 2.2, float(a[1]) if a.size() > 1 else 2.1)
		"iv_stand":
			return Prims.iv_stand()
		"stall_partition":
			return Prims.stall_partition(float(a[0]) if a.size() > 0 else 3.0)
		"pegboard":
			return Prims.pegboard(float(a[0]) if a.size() > 0 else 1.6, 0.9)
		"tool_chest":
			return Prims.tool_chest()
		"steel_shelf":
			return Prims.steel_shelf(float(a[0]) if a.size() > 0 else 1.2, 1.9, 0.5)
		"partition":
			return Prims.partition(float(a[0]), float(a[1]))
		"lectern":
			return Prims.lectern()
		"donation_box":
			return Prims.donation_box()
		"notice_board":
			return Prims.notice_board(float(a[0]) if a.size() > 0 else 1.2, 0.8)
		"hose_rack":
			return Prims.hose_rack()
		"wall_cross":
			return Prims.wall_cross(float(a[0]) if a.size() > 0 else 1.6)
		"candle_stand":
			return Prims.candle_stand()
		"ammo_crate":
			return Prims.ammo_crate()
		"wc_panel":
			return Prims.wc_panel(float(a[0]) if a.size() > 0 else 1.4, float(a[1]) if a.size() > 1 else 2.0)
		"hand_dryer":
			return Prims.hand_dryer()
		"towel_dispenser":
			return Prims.towel_dispenser()
		"whiteboard":
			return Prims.whiteboard(float(a[0]) if a.size() > 0 else 2.4, float(a[1]) if a.size() > 1 else 1.2)
		"projector":
			return Prims.projector()
		"podium":
			return Prims.podium()
		"slatwall":
			return _tool_wall(float(a[0]) if a.size() > 0 else 1.2)
		"paint_can":
			return Prims.paint_can(str(a[0]) if a.size() > 0 else "paint_white")
		"toolbox_small":
			return Prims.toolbox_small()
		"rope_coil":
			return Prims.rope_coil()
		"lumber_rack":
			return Prims.lumber_rack(float(a[0]) if a.size() > 0 else 3.0)
		"ladder_display":
			return Prims.ladder_display()
		"flag_stand":
			return Prims.flag_stand(str(a[0]) if a.size() > 0 else "flag_blue")
		"council_table":
			return Prims.council_table(float(a[0]) if a.size() > 0 else 4.0)
		"binders":
			return Prims.binders(float(a[0]) if a.size() > 0 else 0.5)
		"file_box":
			return Prims.file_box()
		"prep_table":
			return Prims.prep_table(float(a[0]) if a.size() > 0 else 1.5, float(a[1]) if a.size() > 1 else 0.75)
		"commercial_range":
			return Prims.commercial_range(float(a[0]) if a.size() > 0 else 1.2)
		"canopy_hood":
			return Prims.canopy_hood(float(a[0]) if a.size() > 0 else 1.3, float(a[1]) if a.size() > 1 else 1.0)
		"reach_in":
			return Prims.reach_in(float(a[0]) if a.size() > 0 else 1.3, false)
		"reach_in_freezer":
			return Prims.reach_in(float(a[0]) if a.size() > 0 else 1.3, true)
		"steel_sink":
			return Prims.steel_sink(float(a[0]) if a.size() > 0 else 1.2)
		"folding_table":
			return Prims.folding_table(float(a[0]) if a.size() > 0 else 1.8, float(a[1]) if a.size() > 1 else 0.75)
		"laundry_cart":
			return Prims.laundry_cart()
		"laundry_basket":
			return Prims.laundry_basket()
		"linen_stack":
			return Prims.linen_stack()
		"footlocker":
			return Prims.footlocker()
		"kettle":
			return Prims.kettle()
		"vestment_rack":
			return Prims.vestment_rack(float(a[0]) if a.size() > 0 else 1.4)
		"archive_shelf":
			return Prims.steel_shelf(float(a[0]) if a.size() > 0 else 1.2, 2.1, 0.45)
		"wall_cross_s":
			return Prims.wall_cross(0.8)
		"teller_counter":
			return Prims.teller_counter(float(a[0]) if a.size() > 0 else 4.8)
		"queue_line":
			return Prims.queue_line(float(a[0]) if a.size() > 0 else 3.0)
		"vault_door":
			return Prims.vault_door()
		"deposit_boxes":
			return Prims.deposit_boxes(float(a[0]) if a.size() > 0 else 1.5)
		"bottle_shelf":
			return Prims.bottle_shelf(float(a[0]) if a.size() > 0 else 1.2)
		"bottle_gondola":
			return Prims.bottle_gondola(float(a[0]) if a.size() > 0 else 2.4)
		"gift_table":
			return Prims.gift_table(float(a[0]) if a.size() > 0 else 1.4, float(a[1]) if a.size() > 1 else 0.8)
		"book_table":
			return Prims.book_table(float(a[0]) if a.size() > 0 else 1.6, float(a[1]) if a.size() > 1 else 0.9)
		"plough":
			return Prims.plough()
		"harrow":
			return Prims.harrow(float(a[0]) if a.size() > 0 else 2.4)
		"farm_tool_rack":
			return Prims.farm_tool_rack(float(a[0]) if a.size() > 0 else 1.6)
	push_error("[Interiors2] unknown prim %s" % name)
	return null


## Gun rack with long guns standing barrel-up in the slots (ithappy weapon models with the pack material).
static func _gun_rack(slots: int) -> Node3D:
	var r := Prims.gun_rack(slots)
	var x0: float = r.get_meta("slot_x0")
	var mat: Material = load(GUN_MAT) if ResourceLoader.exists(GUN_MAT) else null
	var guns := ["rifle_001.glb", "shotgun_001.glb", "rifle_001.glb", "sniper_rifle_001.glb"]
	for i in slots:
		var path: String = GUNS + guns[i % guns.size()]
		if not ResourceLoader.exists(path):
			continue
		var g := (load(path) as PackedScene).instantiate() as Node3D
		var bb := model_aabb(path)
		var holder := Node3D.new()
		holder.name = "Gun_%d" % i
		# longest axis -> vertical; normalise length to ~1.0 m
		var long_ax := 0 if bb.size.x >= bb.size.z else 2
		var length: float = bb.size[long_ax]
		var s := 1.0 / maxf(length, 0.01)
		g.scale = Vector3.ONE * s
		g.position = -bb.get_center() * s
		if mat != null:
			for mi in g.find_children("*", "MeshInstance3D", true, false):
				(mi as MeshInstance3D).material_override = mat
		holder.add_child(g)
		if long_ax == 0:
			holder.rotation = Vector3(0, PI * 0.5, PI * 0.5)    # x-long gun: stand it on its butt
		else:
			holder.rotation = Vector3(PI * 0.5, 0, 0)
		holder.position = Vector3(x0 + i * 0.22, 0.13 + 0.5, 0.0)
		r.add_child(holder)
	return r


## Footprint size of a spec (cached). Prims depend on their args.
static func spec_size(key: String, args: Array = []) -> Vector3:
	var ck := key + str(args)
	if _size_cache.has(ck):
		return _size_cache[ck]
	var spec: Dictionary = CAT[key]
	var sz := Vector3.ZERO
	if spec.has("p"):
		var n := _make_prim(str(spec["p"]), args)
		if n != null:
			sz = n.get_meta("size")
			n.free()
	else:
		sz = model_aabb(str(spec["m"])).size * float(spec.get("s", 1.0))
	_size_cache[ck] = sz
	return sz


# ======================================================================================================== planner

class Plan:
	const WALL_GAP := 0.03
	const CLEAR_R := 0.4          # half body width for the walk grid (0.8 m walkway)
	const DOOR_DEPTH := 1.2
	const DOOR_W := 1.5
	const CORR_W := 1.0           # entry corridor kept clear straight in from every door ...
	const CORR_MAIN := 2.5        # ... this deep for doors[0] (main / exterior entrance)
	const CORR_OTHER := 2.4       # ... and this deep for every other door (side / interior doors: 2.0 m clear + body)
	const CORR_FAR := 0.65        # in shallow rooms the corridor stops this far short of the opposite wall
	const BACK_MARGIN := 0.5      # "backed" pieces turned away from a door keep this much further off its corridor

	var parent: Node3D
	var kind: String
	var room: AABB
	var x0: float
	var x1: float
	var z0: float
	var z1: float
	var fy: float
	var H: float
	var rng := RandomNumberGenerator.new()
	var doors: Array = []        # [{p: Vector3, side: String, inner: Vector2}]
	var solids: Array = []       # [{r: Rect2, y0, y1, node, group, floor: bool}]
	var keeps: Array = []        # [{r: Rect2, group}] door zones (group -1) and front clearances
	var access: Array = []       # [Vector2] points that must stay reachable
	var created: Array = []      # wrappers
	var containers: Array = []
	var items: Array = []
	var counters: Dictionary = {}
	var group_id := 0
	var table := "wild"
	var cell := 0.25
	var gw := 0
	var gh := 0
	var grid := PackedByteArray()
	var bounds_override := Rect2()
	var vehicles: Array = []     # [{pos, yaw, heading, kind, key, size, door}] vehicles returned as data
	var coverage_r := 0.0        # > 0: every placement must keep all free floor reachable with this half-width
	var relaxed := false         # true while door corridors are relaxed for an essential piece (meta "door_relaxed")

	func setup(p_parent: Node3D, p_kind: String, p_room: AABB, p_doors: Array, seed: int) -> void:
		parent = p_parent
		kind = p_kind
		room = p_room
		x0 = room.position.x
		x1 = room.end.x
		z0 = room.position.z
		z1 = room.end.z
		fy = room.position.y
		H = room.size.y
		rng.seed = hash([seed, p_kind, snappedf(room.size.x, 0.01), snappedf(room.size.z, 0.01)])
		var area := room.size.x * room.size.z
		cell = 0.25 if area < 200.0 else (0.35 if area < 600.0 else 0.5)
		gw = maxi(1, int(ceil(room.size.x / cell)))
		gh = maxi(1, int(ceil(room.size.z / cell)))
		grid.resize(gw * gh)
		grid.fill(0)
		# walls
		for j in gh:
			for i in gw:
				var c := cell_center(i, j)
				if c.x < x0 + CLEAR_R or c.x > x1 - CLEAR_R or c.y < z0 + CLEAR_R or c.y > z1 - CLEAR_R:
					grid[j * gw + i] = 1
		for d in p_doors:
			var dp: Vector3 = d
			var side := nearest_side(Vector2(dp.x, dp.z))
			var n := side_normal(side)
			var on_wall := Vector2(clampf(dp.x, x0, x1), clampf(dp.z, z0, z1))
			var inner := on_wall + n * 0.5
			var di := doors.size()
			var corr := corridor(on_wall, side, CORR_MAIN if di == 0 else CORR_OTHER)
			doors.append({"p": dp, "side": side, "inner": inner, "wall": on_wall, "ok": true, "corr": corr})
			keeps.append({"r": door_zone(on_wall, side), "group": -1, "door": di})
			keeps.append({"r": corr, "group": -1, "door": di, "corr": true})
		# a door whose inner point cannot reach door 0 even in the empty room is not a walkway target
		if doors.size() > 1:
			for i in range(1, doors.size()):
				var save: Array = doors.duplicate(true)
				for k in doors.size():
					doors[k]["ok"] = (k == 0 or k == i)
				var ok := _connected([])
				doors = save
				doors[i]["ok"] = ok

	# ------------------------------------------------------------------ geometry helpers
	func nearest_side(p: Vector2) -> String:
		var d := {"N": absf(p.y - z0), "S": absf(p.y - z1), "W": absf(p.x - x0), "E": absf(p.x - x1)}
		var best := "N"
		for k in ["N", "S", "W", "E"]:
			if d[k] < d[best]:
				best = k
		return best

	func side_normal(side: String) -> Vector2:
		match side:
			"N":
				return Vector2(0, 1)
			"S":
				return Vector2(0, -1)
			"W":
				return Vector2(1, 0)
		return Vector2(-1, 0)

	## Yaw that turns a model's +Z front to face into the room from wall `side`.
	func side_yaw(side: String) -> float:
		match side:
			"N":
				return 0.0
			"S":
				return PI
			"W":
				return PI * 0.5
		return -PI * 0.5

	func opposite(side: String) -> String:
		return {"N": "S", "S": "N", "W": "E", "E": "W"}[side]

	func wall_len(side: String) -> float:
		return room.size.x if side == "N" or side == "S" else room.size.z

	## Wall-frame origin: point on wall `side` at along-wall coordinate t (0..len), local +x along the wall such that
	## local frame rotated by side_yaw maps (1,0) to the along direction.
	func wall_point(side: String, t: float) -> Vector2:
		match side:
			"N":
				return Vector2(x0 + t, z0)
			"S":
				return Vector2(x1 - t, z1)
			"W":
				return Vector2(x0, z1 - t)
		return Vector2(x1, z0 + t)

	## Along-wall coordinate of point p on wall `side` (inverse of wall_point).
	func wall_t(side: String, q: Vector2) -> float:
		match side:
			"N":
				return q.x - x0
			"S":
				return x1 - q.x
			"W":
				return z1 - q.y
		return q.y - z0

	func door_zone(on_wall: Vector2, side: String) -> Rect2:
		var n := side_normal(side)
		var along := Vector2(absf(n.y), absf(n.x))
		var c := on_wall + n * (DOOR_DEPTH * 0.5)
		var sz := along * DOOR_W + Vector2(absf(n.x), absf(n.y)) * DOOR_DEPTH
		return Rect2(c - sz * 0.5, sz)

	## Entry corridor: CORR_W wide, `depth` deep straight in from the door (shortened in shallow rooms so a shallow
	## piece can still stand against the opposite wall).
	func corridor(on_wall: Vector2, side: String, depth: float) -> Rect2:
		var n := side_normal(side)
		var room_d := wall_len("N" if side == "W" or side == "E" else "W")
		var dd := clampf(depth, DOOR_DEPTH, maxf(DOOR_DEPTH, room_d - CORR_FAR))
		var along := Vector2(absf(n.y), absf(n.x))
		var c := on_wall + n * (dd * 0.5)
		var sz := along * CORR_W + Vector2(absf(n.x), absf(n.y)) * dd
		return Rect2(c - sz * 0.5, sz)

	## True when a piece at centre c with yaw wy, size sz turns its back to door d close to its corridor (and the back is
	## not simply against the door's own wall).
	func back_to_door(c: Vector2, wy: float, sz: Vector3, r: Rect2) -> bool:
		var fwd := Vector2(sin(wy), cos(wy))
		for d in doors:
			var n := side_normal(d["side"])
			if fwd.dot(n) < 0.7:
				continue
			var back := c - fwd * (sz.z * 0.5)
			if absf((back - (d["wall"] as Vector2)).dot(n)) < 0.25:
				continue
			if r.intersects((d["corr"] as Rect2).grow(BACK_MARGIN)):
				return true
		return false

	func doors_on(side: String) -> int:
		var n := 0
		for d in doors:
			if d["side"] == side:
				n += 1
		return n

	func main_side() -> String:
		return doors[0]["side"] if doors.size() > 0 else "S"

	## Relative wall: "front" (main door wall), "back", "left", "right".
	func rel(r: String) -> String:
		var f := main_side()
		var order := ["N", "E", "S", "W"]
		var i := order.find(f)
		match r:
			"front":
				return f
			"back":
				return order[(i + 2) % 4]
			"left":
				return order[(i + 1) % 4]
		return order[(i + 3) % 4]

	## Walls sorted: no doors first, then longest first.
	func quiet_walls(exclude: Array = []) -> Array:
		var out: Array = []
		for s in ["N", "E", "S", "W"]:
			if not exclude.has(s):
				out.append(s)
		out.sort_custom(func(a, b):
			var da := doors_on(a)
			var db := doors_on(b)
			if da != db:
				return da < db
			return wall_len(a) > wall_len(b))
		return out

	func long_axis_x() -> bool:
		return room.size.x >= room.size.z

	static func rot2(v: Vector2, yaw: float) -> Vector2:
		# rotation about +Y by yaw applied to (x, z)
		return Vector2(v.x * cos(yaw) + v.y * sin(yaw), -v.x * sin(yaw) + v.y * cos(yaw))

	static func rot_size(sz: Vector3, yaw: float) -> Vector2:
		var c := absf(cos(yaw))
		var s := absf(sin(yaw))
		return Vector2(c * sz.x + s * sz.z, s * sz.x + c * sz.z)

	func cell_center(i: int, j: int) -> Vector2:
		return Vector2(x0 + (i + 0.5) * cell, z0 + (j + 0.5) * cell)

	func cell_of(p: Vector2) -> Vector2i:
		return Vector2i(clampi(int((p.x - x0) / cell), 0, gw - 1), clampi(int((p.y - z0) / cell), 0, gh - 1))

	func inside(r: Rect2, margin: float) -> bool:
		var b := Rect2(x0 + margin, z0 + margin, room.size.x - 2 * margin, room.size.z - 2 * margin)
		if bounds_override.size != Vector2.ZERO:
			b = b.intersection(bounds_override)
		return b.encloses(r)

	# ------------------------------------------------------------------ placement core
	## members: Array of {k: key, a: args, pos: Vector2 (frame-local centre), yaw: local yaw, y: base height,
	##                    tuck: member index this one is tucked under, on: member index it stands on, keep_out: bool}
	## Returns Array of created wrappers (same order) or [] when it does not fit.
	func try_group(members: Array, origin: Vector2, fyaw: float, opts: Dictionary = {}) -> Array:
		var plan: Array = []
		var gid := group_id + 1
		for m in members:
			var key: String = m["k"]
			var spec: Dictionary = _Self.CAT[key]
			var args: Array = m.get("a", [])
			var sz := _Self.spec_size(key, args)
			if sz == Vector3.ZERO:
				return []
			var wy: float = fyaw + float(m.get("yaw", 0.0))
			var c: Vector2 = origin + rot2(m["pos"], fyaw)
			var fs := rot_size(sz, wy)
			var r := Rect2(c - fs * 0.5, fs)
			var y0: float = float(m.get("y", spec.get("y", 0.0)))
			if m.has("on"):
				var host: Dictionary = plan[int(m["on"])]
				y0 = host["y1"]
			var y1: float = y0 + sz.y
			var solid: bool = bool(spec.get("col", true)) and not bool(spec.get("walk", false))
			var e := {"key": key, "args": args, "c": c, "yaw": wy, "r": r, "y0": y0, "y1": y1, "sz": sz, "solid": solid,
				"m": m, "spec": spec, "floor": y0 < 1.0 and not m.has("on")}
			var clear: float = float(m.get("c", spec.get("c", 0.0)))
			if clear > 0.0:
				var fwd := Vector2(sin(wy), cos(wy))
				var fc := c + fwd * (rot_size(sz, 0.0).y * 0.5 + clear * 0.5)
				var cs := rot_size(Vector3(sz.x, 0, clear), wy)
				e["clear"] = Rect2(fc - cs * 0.5, cs)
				e["acc"] = c + fwd * (sz.z * 0.5 + 0.45)
			plan.append(e)
		# --- checks
		for i in plan.size():
			var e: Dictionary = plan[i]
			var m: Dictionary = e["m"]
			if not inside(e["r"], WALL_GAP - 0.001):
				return []
			if e["y1"] > H - 0.04:
				return []
			if not e["solid"] and not e["floor"]:
				continue
			if e["solid"]:
				for s in solids:
					if _ov(e, s):
						return []
				for j in plan.size():
					if j == i or not plan[j]["solid"]:
						continue
					if int(m.get("tuck", -1)) == j or int(plan[j]["m"].get("tuck", -1)) == i:
						continue
					if int(m.get("on", -1)) == j or int(plan[j]["m"].get("on", -1)) == i:
						continue
					if j < i and _ov(e, plan[j]):
						return []
			if e["floor"] and e["solid"] and not opts.get("ignore_keeps", false):
				var skip_door: int = int(opts.get("skip_door", -99))
				for k in keeps:
					if int(k.get("door", -1)) == skip_door and skip_door >= 0:
						continue
					if (e["r"] as Rect2).intersects(k["r"]):
						return []
				if (_Self.BACKED.has(e["key"]) or bool(e["spec"].get("back", false))) and back_to_door(e["c"], e["yaw"], e["sz"], e["r"]):
					return []
				# other members' clearances (except the one we are tucked into / belong to)
				for j in plan.size():
					if j == i or not plan[j].has("clear"):
						continue
					if int(m.get("tuck", -1)) == j or bool(m.get("in_clear", false)):
						continue
					if (e["r"] as Rect2).intersects(plan[j]["clear"]):
						return []
			if e.has("clear"):
				var cr: Rect2 = e["clear"]
				if not inside(cr, 0.0):
					return []
				for s in solids:
					if s["floor"] and (s["r"] as Rect2).intersects(cr):
						return []
		# --- walk grid connectivity
		if not opts.get("no_walk", false):
			var marks := PackedInt32Array()
			for e in plan:
				if e["solid"] and e["floor"]:
					_mark(e["r"], marks)
			var ok := _connected(plan)
			for idx in marks:
				grid[idx] = 0
			if not ok:
				return []
		if coverage_r > 0.0 and not opts.get("no_cover", false):
			if not coverage_ok(plan):
				return []
		# --- commit
		group_id = gid
		var out: Array = []
		for e in plan:
			var node := _build(e, gid)
			out.append(node)
			e["node"] = node
		for i in plan.size():
			var e: Dictionary = plan[i]
			var m: Dictionary = e["m"]
			if m.has("on"):
				out[i].set_meta("on", str(out[int(m["on"])].name))
			if m.has("tuck"):
				out[i].set_meta("tucked", str(out[int(m["tuck"])].name))
			if e["solid"]:
				solids.append({"r": e["r"], "y0": e["y0"], "y1": e["y1"], "node": out[i], "floor": e["floor"]})
				if e["floor"]:
					var dummy := PackedInt32Array()
					_mark(e["r"], dummy)
			if e.has("clear"):
				keeps.append({"r": e["clear"], "group": gid})
			if e.has("acc") and (e["spec"].has("loot") or bool(e["spec"].get("access", false))) and not opts.get("no_walk", false):
				access.append({"p": e["acc"], "group": gid})
		return out

	## Last resort for an essential piece (the bed of a tiny bedroom): drop the entry corridors (the 1.2 m door zones stay)
	## of the secondary doors, or of all doors when `all`. Pieces placed meanwhile get meta "door_relaxed".
	func relax_corridors(all: bool) -> Array:
		var removed: Array = keeps.filter(func(k): return k.get("corr", false) and (all or int(k["door"]) != 0))
		keeps = keeps.filter(func(k): return not removed.has(k))
		relaxed = true
		return removed

	func restore_corridors(removed: Array) -> void:
		keeps.append_array(removed)
		relaxed = false

	## Free-floor coverage: with a body half-width of coverage_r every free floor cell (fine 0.1 m grid) must be reachable
	## from the main door, so no piece (a bed across the room) cuts off part of the floor. Tiny pockets <= 0.15 m2 allowed.
	func coverage_ok(plan: Array) -> bool:
		if doors.is_empty():
			return true
		var cs := 0.1
		var r := coverage_r
		var cw := maxi(1, int(ceil(room.size.x / cs)))
		var ch := maxi(1, int(ceil(room.size.z / cs)))
		var g := PackedByteArray()
		g.resize(cw * ch)
		g.fill(0)
		for j in ch:
			for i in cw:
				var cx := x0 + (i + 0.5) * cs
				var cz := z0 + (j + 0.5) * cs
				if cx < x0 + r or cx > x1 - r or cz < z0 + r or cz > z1 - r:
					g[j * cw + i] = 1
		var rects: Array = []
		for sd in solids:
			if sd["floor"]:
				rects.append(sd["r"])
		for e in plan:
			if e["solid"] and e["floor"]:
				rects.append(e["r"])
		for rr in rects:
			var gr: Rect2 = (rr as Rect2).grow(r)
			var i0 := clampi(int((gr.position.x - x0) / cs), 0, cw - 1)
			var i1 := clampi(int((gr.end.x - x0) / cs), 0, cw - 1)
			var j0 := clampi(int((gr.position.y - z0) / cs), 0, ch - 1)
			var j1 := clampi(int((gr.end.y - z0) / cs), 0, ch - 1)
			for j in range(j0, j1 + 1):
				for i in range(i0, i1 + 1):
					var cx := x0 + (i + 0.5) * cs
					var cz := z0 + (j + 0.5) * cs
					if cx > gr.position.x and cx < gr.end.x and cz > gr.position.y and cz < gr.end.y:
						g[j * cw + i] = 1
		var sp: Vector2 = doors[0]["inner"]
		var si := clampi(int((sp.x - x0) / cs), 0, cw - 1)
		var sj := clampi(int((sp.y - z0) / cs), 0, ch - 1)
		var start := -1
		var bd := 1e9
		for dj in range(-4, 5):
			for di in range(-4, 5):
				var i := si + di
				var j := sj + dj
				if i < 0 or j < 0 or i >= cw or j >= ch or g[j * cw + i] != 0:
					continue
				if di * di + dj * dj < bd:
					bd = di * di + dj * dj
					start = j * cw + i
		if start < 0:
			return true      # the door itself is checked by the walk grid
		var seen := PackedByteArray()
		seen.resize(cw * ch)
		seen.fill(0)
		var q := PackedInt32Array([start])
		seen[start] = 1
		var qi := 0
		while qi < q.size():
			var idx: int = q[qi]
			qi += 1
			var i := idx % cw
			var j := idx / cw
			for nb in [idx - 1 if i > 0 else -1, idx + 1 if i < cw - 1 else -1, idx - cw if j > 0 else -1, idx + cw if j < ch - 1 else -1]:
				if nb >= 0 and seen[nb] == 0 and g[nb] == 0:
					seen[nb] = 1
					q.append(nb)
		var lost := 0
		for k in cw * ch:
			if g[k] == 0 and seen[k] == 0:
				lost += 1
		return lost * cs * cs <= 0.15

	## Reserve floor for a vehicle that the world generator spawns as a drivable car (no node is created here).
	## The footprint becomes a solid, a 0.6 m margin around it and the lane from its nose to door `door_idx` stay clear.
	func reserve_vehicle(key: String, c: Vector2, wy: float, door_idx: int) -> bool:
		var sz := _Self.spec_size(key)
		if sz == Vector3.ZERO or sz.y > H - 0.04:
			return false
		var fs := rot_size(sz, wy)
		var r := Rect2(c - fs * 0.5, fs)
		if not inside(r, WALL_GAP):
			return false
		var e := {"r": r, "y0": 0.0, "y1": sz.y}
		for sd in solids:
			if _ov(e, sd):
				return false
		for k in keeps:
			if int(k.get("door", -1)) == door_idx:
				continue
			if r.intersects(k["r"]):
				return false
		var fwd := Vector2(sin(wy), cos(wy))
		var nose := c + fwd * (sz.z * 0.5)
		var w: Vector2 = doors[door_idx]["wall"]
		var lane_len := maxf((w - nose).dot(fwd), 0.05)
		var lc := nose + fwd * (lane_len * 0.5)
		var ls := rot_size(Vector3(sz.x, 0, lane_len), wy)
		var lane := Rect2(lc - ls * 0.5, ls)
		for sd in solids:
			if sd["floor"] and (sd["r"] as Rect2).intersects(lane):
				return false
		var marks := PackedInt32Array()
		_mark(r, marks)
		var ok := _connected([])
		for idx in marks:
			grid[idx] = 0
		if not ok:
			return false
		solids.append({"r": r, "y0": 0.0, "y1": sz.y, "node": null, "floor": true})
		var dummy := PackedInt32Array()
		_mark(r, dummy)
		var bounds := Rect2(x0, z0, room.size.x, room.size.z)
		# room to open the doors on both sides (0.5 m) and to walk round the back (0.3 m)
		var side_ax := Vector2(absf(cos(wy)), absf(sin(wy)))
		var long_ax := Vector2(absf(sin(wy)), absf(cos(wy)))
		var mg := side_ax * 0.5 + long_ax * 0.3
		keeps.append({"r": Rect2(r.position - mg, r.size + mg * 2.0).intersection(bounds), "group": -4})
		keeps.append({"r": lane, "group": -4})
		var hd := wrapf(wy + PI, -PI, PI)
		vehicles.append({"pos": Vector3(c.x, fy, c.y), "yaw": wy, "heading": hd, "kind": str(_Self.VEHICLE_KINDS.get(key, key)),
			"key": key, "size": sz, "door": door_idx})
		return true

	## Undo placed wrappers (and anything standing on them); rebuilds the walk grid.
	func remove(nodes: Array) -> void:
		var names := {}
		for n in nodes:
			names[str(n.name)] = true
		for w in created.duplicate():
			if w.has_meta("on") and names.has(str(w.get_meta("on"))):
				nodes.append(w)
		var gids := {}
		for n in nodes:
			if not is_instance_valid(n):
				continue
			gids[int(n.get_meta("group", -999))] = true
			solids = solids.filter(func(sd): return sd["node"] != n)
			var nm := str(n.name)
			containers = containers.filter(func(c): return c["node"] != nm)
			created.erase(n)
			n.get_parent().remove_child(n)
			n.free()
		keeps = keeps.filter(func(k): return not gids.has(int(k["group"])))
		access = access.filter(func(a): return not gids.has(int(a["group"])))
		_rebuild_grid()

	func _rebuild_grid() -> void:
		for j in gh:
			for i in gw:
				var c := cell_center(i, j)
				grid[j * gw + i] = 1 if (c.x < x0 + CLEAR_R or c.x > x1 - CLEAR_R or c.y < z0 + CLEAR_R or c.y > z1 - CLEAR_R) else 0
		var dummy := PackedInt32Array()
		for sd in solids:
			if sd["floor"]:
				_mark(sd["r"], dummy)

	static func _ov(a: Dictionary, b: Dictionary) -> bool:
		var ra: Rect2 = a["r"]
		var rb: Rect2 = b["r"]
		if not ra.grow(-0.004).intersects(rb.grow(-0.004)):
			return false
		return a["y0"] < b["y1"] - 0.004 and b["y0"] < a["y1"] - 0.004

	func _mark(r: Rect2, marks: PackedInt32Array) -> void:
		var g := r.grow(CLEAR_R)
		var a := cell_of(g.position)
		var b := cell_of(g.end)
		for j in range(a.y, b.y + 1):
			for i in range(a.x, b.x + 1):
				var c := cell_center(i, j)
				if g.has_point(c):
					var idx := j * gw + i
					if grid[idx] == 0:
						grid[idx] = 1
						marks.append(idx)

	## Flood from the first door; every door, every registered access point and the new members' access points must
	## be reachable.
	func _connected(plan: Array) -> bool:
		var targets: Array = []
		for d in doors:
			if d.get("ok", true):
				targets.append(d["inner"])
		var n_doors := targets.size()
		for a in access:
			targets.append(a["p"])
		for e in plan:
			if e.has("acc") and (e["spec"].has("loot") or bool(e["spec"].get("access", false))):
				targets.append(e["acc"])
		if targets.is_empty():
			return true
		var start := _free_near(targets[0], 3)
		if start < 0:
			return false
		var seen := PackedByteArray()
		seen.resize(gw * gh)
		seen.fill(0)
		var q := PackedInt32Array([start])
		seen[start] = 1
		var qi := 0
		while qi < q.size():
			var idx: int = q[qi]
			qi += 1
			var i := idx % gw
			var j := idx / gw
			if i > 0 and seen[idx - 1] == 0 and grid[idx - 1] == 0:
				seen[idx - 1] = 1
				q.append(idx - 1)
			if i < gw - 1 and seen[idx + 1] == 0 and grid[idx + 1] == 0:
				seen[idx + 1] = 1
				q.append(idx + 1)
			if j > 0 and seen[idx - gw] == 0 and grid[idx - gw] == 0:
				seen[idx - gw] = 1
				q.append(idx - gw)
			if j < gh - 1 and seen[idx + gw] == 0 and grid[idx + gw] == 0:
				seen[idx + gw] = 1
				q.append(idx + gw)
		for ti in targets.size():
			var c := _free_near(targets[ti], 3 if ti < n_doors else 1)
			if c < 0 or seen[c] == 0:
				return false
		return true

	## Free grid cell at/near point p (within one cell), -1 if none.
	func _free_near(p: Vector2, rad: int = 3) -> int:
		var c := cell_of(p)
		var best := -1
		var bd := 1e9
		for dj in range(-rad, rad + 1):
			for di in range(-rad, rad + 1):
				var i := c.x + di
				var j := c.y + dj
				if i < 0 or j < 0 or i >= gw or j >= gh:
					continue
				var idx := j * gw + i
				if grid[idx] != 0:
					continue
				var d := cell_center(i, j).distance_squared_to(p)
				if d < bd:
					bd = d
					best = idx
		return best

	func _unique(label: String) -> String:
		var n: int = counters.get(label, 0)
		while parent.has_node(NodePath("%s_%d" % [label, n])):
			n += 1
		counters[label] = n + 1
		return "%s_%d" % [label, n]

	func _build(e: Dictionary, gid: int) -> Node3D:
		var spec: Dictionary = e["spec"]
		var w := Node3D.new()
		w.name = _unique(str(spec.get("l", "Prop")))
		var model := _Self.make_model(e["key"], e["args"])
		w.position = Vector3((e["c"] as Vector2).x, fy + float(e["y0"]), (e["c"] as Vector2).y)
		w.rotation.y = e["yaw"]
		parent.add_child(w)
		if model != null:
			w.add_child(model)
		w.set_meta("interior_kind", kind)
		w.set_meta("piece", e["key"])
		w.set_meta("solid", e["solid"])
		w.set_meta("group", gid)
		w.set_meta("size", e["sz"])
		if relaxed:
			w.set_meta("door_relaxed", true)
		if bool(spec.get("walk", false)):
			w.set_meta("walkable", true)
		var sz: Vector3 = e["sz"]
		if e["solid"]:
			var body := StaticBody3D.new()
			body.name = "Body"
			var cs := CollisionShape3D.new()
			cs.name = "Shape"
			var bs := BoxShape3D.new()
			bs.size = sz
			cs.shape = bs
			cs.position = Vector3(0, sz.y * 0.5, 0)
			body.add_child(cs)
			w.add_child(body)
		created.append(w)
		if spec.has("loot"):
			var lt: Array = spec["loot"]
			var tbl: String = str(e["m"].get("table", table if table != "" else str(lt[1])))
			containers.append({"pos": w.position, "yaw": float(e["yaw"]), "kind": str(lt[0]), "table": tbl,
				"node": str(w.name), "size": sz})
		return w

	## Room default loot table overrides the catalog default for generic containers (cupboards, shelves...).
	func _table_for(default_table: String) -> String:
		return table if table != "" else default_table

	# ------------------------------------------------------------------ convenience placement
	## One piece against wall `side`, sliding along it. mode: "start" | "end" | "center" | "any" (seeded) | float t.
	func put(key: String, side: String, mode = "any", opts: Dictionary = {}) -> Node3D:
		var g := put_group([{"k": key, "a": opts.get("a", []), "pos": Vector2(0, 0), "yaw": 0.0}], side, mode, opts)
		return g[0] if g.size() > 0 else null

	## put() on the first wall of `sides` (rotated to start at index `first`) where it fits.
	func put_any(key: String, sides: Array, mode = "any", opts: Dictionary = {}, first: int = 0) -> Node3D:
		for i in sides.size():
			var n := put(key, sides[(first + i) % sides.size()], mode, opts)
			if n != null:
				return n
		return null

	func put_group_any(members: Array, sides: Array, mode = "any", opts: Dictionary = {}, first: int = 0) -> Array:
		for i in sides.size():
			var g := put_group(members, sides[(first + i) % sides.size()], mode, opts)
			if g.size() > 0:
				return g
		return []

	## Wall that a piece with world forward `fwd` (x, z) is facing.
	func side_facing(fwd: Vector2) -> String:
		if absf(fwd.x) > absf(fwd.y):
			return "E" if fwd.x > 0 else "W"
		return "S" if fwd.y > 0 else "N"

	## A group in wall-frame coordinates (local +z = out of the wall, member pos = centre; members with pos.y == 0 are
	## pushed off the wall by half their depth automatically when opts.auto_depth (default true)).
	func put_group(members: Array, side: String, mode = "any", opts: Dictionary = {}) -> Array:
		var ms: Array = []
		var minx := 1e9
		var maxx := -1e9
		for m in members:
			var mm: Dictionary = m.duplicate()
			var sz := _Self.spec_size(mm["k"], mm.get("a", []))
			var fs := rot_size(sz, float(mm.get("yaw", 0.0)))
			var pos: Vector2 = mm["pos"]
			if opts.get("auto_depth", true) and not mm.get("abs", false):
				pos.y += fs.y * 0.5 + WALL_GAP + float(opts.get("off", 0.0))
			mm["pos"] = pos
			minx = minf(minx, pos.x - fs.x * 0.5)
			maxx = maxf(maxx, pos.x + fs.x * 0.5)
			ms.append(mm)
		var L := wall_len(side)
		var lo := -minx + WALL_GAP + 0.001
		var hi := L - maxx - WALL_GAP - 0.001
		if hi < lo:
			return []
		var ts: Array = []
		var step: float = float(opts.get("step", 0.1))
		if typeof(mode) == TYPE_FLOAT:
			ts.append(clampf(mode, lo, hi))
		var n := int((hi - lo) / step) + 1
		var seq: Array = []
		for i in n:
			seq.append(lo + i * step)
		seq.append(hi)
		match str(mode):
			"start":
				ts.append_array(seq)
			"end":
				seq.reverse()
				ts.append_array(seq)
			"center":
				var mid := (lo + hi) * 0.5
				seq.sort_custom(func(a, b): return absf(a - mid) < absf(b - mid))
				ts.append_array(seq)
			_:
				if typeof(mode) != TYPE_FLOAT or opts.get("slide", true):
					var k0 := rng.randi_range(0, seq.size() - 1)
					for i in seq.size():
						ts.append(seq[(k0 + i) % seq.size()])
		var yaw := side_yaw(side)
		for t in ts:
			var o := wall_point(side, t)
			var res := try_group(ms, o, yaw, opts)
			if res.size() > 0:
				return res
		return []

	## Group at a free position: frame origin + yaw given directly.
	func put_at(members: Array, origin: Vector2, yaw: float, opts: Dictionary = {}) -> Array:
		return try_group(members, origin, yaw, opts)

	## Try several candidate free-standing origins (Array of Vector2) for a group; first that fits wins.
	func put_try(members: Array, origins: Array, yaw: float, opts: Dictionary = {}) -> Array:
		for o in origins:
			var r := try_group(members, o, yaw, opts)
			if r.size() > 0:
				return r
		return []

	## Small item on top of a host piece (no collision checks against the host). frac = offset in host-local fractions
	## of its footprint (-0.5..0.5), local yaw relative to the host.
	func put_on(host: Node3D, key: String, frac: Vector2 = Vector2.ZERO, lyaw: float = 0.0) -> Node3D:
		if host == null:
			return null
		var hs: Vector3 = host.get_meta("size")
		var hy := host.position.y - fy + hs.y
		var spec: Dictionary = _Self.CAT[key]
		var sz := _Self.spec_size(key, [])
		var lp := Vector2(frac.x * maxf(hs.x - sz.x, 0.0), frac.y * maxf(hs.z - sz.z, 0.0))
		var c := Vector2(host.position.x, host.position.z) + rot2(lp, host.rotation.y)
		var wy := host.rotation.y + lyaw
		var fs := rot_size(sz, wy)
		var e := {"key": key, "args": [], "c": c, "yaw": wy, "r": Rect2(c - fs * 0.5, fs), "y0": hy, "y1": hy + sz.y,
			"sz": sz, "solid": bool(spec.get("col", true)), "m": {}, "spec": spec, "floor": false}
		if hy + sz.y > H - 0.04:
			return null
		var w := _build(e, group_id)
		w.set_meta("on", str(host.name))
		if e["solid"]:
			solids.append({"r": e["r"], "y0": e["y0"], "y1": e["y1"], "node": w, "floor": false})
		return w

	## Loot item lying on top of a host (or on the floor when host is null at p).
	func item_on(host: Node3D, category: String = "", frac: Vector2 = Vector2(-9, -9)) -> void:
		if host == null:
			return
		var hs: Vector3 = host.get_meta("size")
		if frac.x < -1.0:
			frac = Vector2(rng.randf_range(-0.3, 0.3), rng.randf_range(-0.25, 0.25))
		var lp := Vector2(frac.x * hs.x, frac.y * hs.z)
		var c := Vector2(host.position.x, host.position.z) + rot2(lp, host.rotation.y)
		add_item(Vector3(c.x, host.position.y + hs.y + 0.02, c.y), category)

	func add_item(pos: Vector3, category: String = "") -> void:
		var pick := _Self.roll_item(table, category, rng)
		if pick.is_empty():
			return
		items.append({"pos": pos, "category": pick["category"], "item": pick["item"], "table": table})

	## Loot items on free, reachable floor cells (n of them), away from walls/doors.
	func floor_items(n: int, category: String = "") -> void:
		var free: Array = []
		for j in gh:
			for i in gw:
				if grid[j * gw + i] == 0:
					var c := cell_center(i, j)
					var bad := false
					for k in keeps:
						if (k["r"] as Rect2).has_point(c) and int(k["group"]) == -1:
							bad = true
					if not bad:
						free.append(c)
		for k in n:
			if free.is_empty():
				return
			var c: Vector2 = free[rng.randi_range(0, free.size() - 1)]
			add_item(Vector3(c.x, fy + 0.02, c.y), category)

	func finish() -> void:
		var own: Node = parent.owner if parent.owner != null else null
		if own == null:
			return
		for w in created:
			_own(w, own)

	func _own(n: Node, own: Node) -> void:
		n.owner = own
		if n.scene_file_path != "" and n != own:
			if n is Node3D and _has_override(n):
				own.set_editable_instance(n, true)
			return
		for c in n.get_children():
			_own(c, own)

	func _has_override(n: Node) -> bool:
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			if mi.material_override != null:
				return true
			for i in mi.get_surface_override_material_count():
				if mi.get_surface_override_material(i) != null:
					return true
		for c in n.get_children():
			if _has_override(c):
				return true
		return false


# ======================================================================================================== loot

## {"category": item type, "item": id} rolled from `table` (restricted to `category` when given).
static func roll_item(table: String, category: String, rng: RandomNumberGenerator) -> Dictionary:
	var tables: Dictionary = ItemDB._tables()
	var t: Dictionary = tables.get(table, tables.get("wild", {}))
	var entries: Array = []
	var total := 0.0
	for e in (t.get("entries", []) as Array):
		var id: String = str(e[0])
		var typ: String = str(ItemDB.get_item(id).get("type", ""))
		if category != "" and typ != category:
			continue
		entries.append([id, float(e[1]), typ])
		total += float(e[1])
	if entries.is_empty():
		if category == "":
			return {}
		for id in ItemDB.all_ids():
			if str(ItemDB.get_item(id).get("type", "")) == category:
				return {"category": category, "item": id}
		return {}
	var r := rng.randf() * total
	for e in entries:
		r -= float(e[1])
		if r <= 0.0:
			return {"category": e[2], "item": e[0]}
	return {"category": entries[-1][2], "item": entries[-1][0]}


# ======================================================================================================== recipes
# Conventions: put(key, side, mode) stands a piece with its back to wall `side`, facing into the room.
# Wall-frame group coordinates: x along the wall, y (z) out of the wall; member pos.y is added on top of its half depth.

static func _m(k: String, x: float = 0.0, z: float = 0.0, yaw: float = 0.0, extra: Dictionary = {}) -> Dictionary:
	var d := {"k": k, "pos": Vector2(x, z), "yaw": yaw}
	for key in extra:
		d[key] = extra[key]
	return d


static func _pick(p: Plan, arr: Array):
	return arr[p.rng.randi_range(0, arr.size() - 1)]


## Bed with headboard to the wall, nightstands both sides (dropped when tight), lamps + an item on a nightstand.
static func _bed_group(p: Plan, bed: String, sides: Array, white: bool = false, lamps: bool = true) -> Array:
	var bs := spec_size(bed)
	var ns := spec_size("nightstand")
	var nk := "nightstand_white" if white else "nightstand"
	var off := bs.x * 0.5 + ns.x * 0.5 + 0.05
	var variants := [
		[_m(bed, 0, 0), _m(nk, -off, 0), _m(nk, off, 0)],
		[_m(bed, 0, 0), _m(nk, off, 0)],
		[_m(bed, 0, 0), _m(nk, -off, 0)],
		[_m(bed, 0, 0)]]
	for v in variants:
		for s in sides:
			var g := p.put_group(v, s, "center")
			if g.size() > 0:
				for i in range(1, g.size()):
					if lamps:
						p.put_on(g[i], "lamp_table", Vector2(0, -0.2))
				if g.size() > 1:
					p.item_on(g[1], "")
				return g
	return []


static func _living(p: Plan, rustic: bool) -> void:
	p.table = "farm" if rustic else "wild"
	var W := p.room.size.x
	var D := p.room.size.z
	var walls := p.quiet_walls()
	var sofa := "sofa" if rustic or p.rng.randf() < 0.5 else "sofa_blue"
	var arm := "armchair" if sofa == "sofa" else "armchair_blue"
	var placed_tv := false
	# TV wall + sofa on the opposite wall (or free-standing facing the TV when the room is deep)
	for tv_side in walls:
		var opp := p.opposite(tv_side)
		var depth := p.wall_len("N" if tv_side == "W" or tv_side == "E" else "W")
		if depth < 2.8:
			continue
		var tv := p.put("tv_cabinet", tv_side, "center")
		if tv == null:
			continue
		# sofa: same along-wall position, facing the TV
		var tvp := Vector2(tv.position.x, tv.position.z)
		var n := p.side_normal(tv_side)
		var ss := spec_size(sofa)
		var dist := clampf(depth - 0.6 - 0.03, 2.2, 3.4)
		var c := tvp + n * dist
		var g := p.put_at([_m(sofa, 0, 0)], c, p.side_yaw(opp))
		if g.is_empty():
			for dd in [3.0, 2.6, 2.3]:
				g = p.put_at([_m(sofa, 0, 0)], tvp + n * dd, p.side_yaw(opp))
				if g.size() > 0:
					break
		if g.is_empty():
			p.remove([tv])
			continue
		p.put_on(tv, "tv_vintage" if rustic else "tv", Vector2(0, -0.1))
		placed_tv = true
		var sofa_n: Node3D = g[0]
		var sp := Vector2(sofa_n.position.x, sofa_n.position.z)
		var mid := (sp + tvp) * 0.5 + n * 0.1
		var dir_len := sp.distance_to(tvp)
		p.put_at([_m("rug", 0, 0)], mid, p.side_yaw(tv_side), {"no_walk": true})
		var ct_off := ss.z * 0.5 + float(CAT[sofa]["c"]) + spec_size("coffee_table").z * 0.5 + 0.03
		var ct := p.put_at([_m("coffee_table_glass" if not rustic else "coffee_table", 0, 0)], sp - n * ct_off, p.side_yaw(tv_side) + 0.0)
		if ct.size() > 0:
			p.item_on(ct[0], "")
			if p.rng.randf() < 0.6:
				p.put_on(ct[0], "books", Vector2(0.3, 0.0), 0.3)
		# armchairs either side of the coffee table, facing in
		var along := Vector2(n.y, -n.x)
		var ac := sp - n * ct_off
		var a1 := p.put_at([_m(arm, 0, 0)], ac + along * (ss.x * 0.5 + 0.55), atan2(-along.x, -along.y))
		if a1.is_empty() or W * D > 16.0:
			p.put_at([_m(arm, 0, 0)], ac - along * (ss.x * 0.5 + 0.55), atan2(along.x, along.y))
		# floor lamp beside the sofa
		p.put_at([_m("lamp_floor", 0, 0)], sp + along * (ss.x * 0.5 + 0.2) + n * 0.1, 0.0)
		break
	if not placed_tv:
		# small room: sofa against the quietest wall + coffee table
		var g := p.put_group([_m(sofa, 0, 0), _m("coffee_table", 0, 1.25, 0, {"in_clear": true})], walls[0], "center")
		if g.is_empty():
			p.put(arm, walls[0], "center")
	var used := {}
	if p.put_any("bookcase_wide" if W * D > 14.0 else "bookcase", walls, "any", {}, 1) == null:
		p.put_any("bookcase", walls, "any", {}, 1)
	var dr := p.put_any("dresser", walls, "any", {}, 2)
	if dr != null:
		p.put_on(dr, "radio" if rustic else "books", Vector2(0.25, 0))
		p.item_on(dr, "")
	if rustic:
		p.put("coat_rack", p.rel("front"), "start")
	for s in walls:
		if p.put("plant", s, "start") != null:
			break
	p.floor_items(1)


static func _kitchen(p: Plan, rustic: bool) -> void:
	p.table = "farm" if rustic else "gas_station"
	var walls := p.quiet_walls()
	var stove := "stove" if rustic or p.rng.randf() < 0.5 else "stove_electric"
	var fridge := "fridge_large" if p.room.size.x * p.room.size.z > 12.0 else "fridge"
	var runs := [
		[fridge, "counter_cupboard", "sink", "counter_drawer", stove, "counter", "counter_drawer"],
		[fridge, "counter_cupboard", "sink", "counter_drawer", stove, "counter"],
		[fridge, "counter_cupboard", "sink", stove, "counter"],
		[fridge, "sink", "counter_cupboard", stove],
		[fridge, "sink", stove],
		["fridge", "sink"]]
	var run_nodes: Array = []
	for run in runs:
		var ms: Array = []
		var x := 0.0
		var total := 0.0
		for k in run:
			total += spec_size(k).x
		for k in run:
			var w := spec_size(k).x
			ms.append(_m(k, x - total * 0.5 + w * 0.5, 0))
			x += w
		for s in walls:
			run_nodes = p.put_group(ms, s, "start")
			if run_nodes.size() > 0:
				break
		if run_nodes.size() > 0:
			break
	var counters_on: Array = []
	for n in run_nodes:
		var k: String = n.get_meta("piece")
		if k.begins_with("counter"):
			counters_on.append(n)
		# wall cabinets above counters and sink, hood above the stove (only when the ceiling allows)
		if k.begins_with("counter") or k == "sink":
			_wall_mount(p, n, "wall_cabinet_d" if k == "sink" else "wall_cabinet")
		elif k.begins_with("stove"):
			_wall_mount(p, n, "hood")
	var extras := ["microwave", "coffee_machine", "toaster", "blender"]
	for i in counters_on.size():
		if i < extras.size():
			p.put_on(counters_on[i], extras[i], Vector2(0.15 if i % 2 == 0 else -0.15, -0.25))
		p.item_on(counters_on[i], "consumable", Vector2(-0.25, 0.15))
	# table + chairs in the free floor
	_dining(p, "table_rustic" if rustic else "table", "chair" if rustic else "chair_cushion")
	p.put("trash", walls[0], "end")
	if rustic:
		p.put("barrel_wood", walls[1 % walls.size()], "start")


## Mount a wall piece directly above a floor piece standing at a wall (same yaw / back line).
static func _wall_mount(p: Plan, host: Node3D, key: String) -> void:
	var hs: Vector3 = host.get_meta("size")
	var ws := spec_size(key)
	var spec: Dictionary = CAT[key]
	var y: float = float(spec.get("y", 1.4))
	if y + ws.y > p.H - 0.05:
		return
	var yaw := host.rotation.y
	var fwd := Vector2(sin(yaw), cos(yaw))
	var c := Vector2(host.position.x, host.position.z) - fwd * (hs.z * 0.5 - ws.z * 0.5)
	p.try_group([_m(key, 0, 0, 0, {"y": y})], c, yaw, {"no_walk": true})


## Dining table with chairs on the long sides (tucked), in the largest free floor area.
static func _dining(p: Plan, table: String, chair: String, max_chairs: int = 6) -> Node3D:
	var ts := spec_size(table)
	var cs := spec_size(chair)
	var variants: Array = []
	var cz := ts.z * 0.5 + cs.z * 0.5 - 0.12
	if max_chairs >= 6:
		variants.append([_m(table, 0, 0), _m(chair, -0.5, cz, PI, {"tuck": 0}), _m(chair, 0.5, cz, PI, {"tuck": 0}),
			_m(chair, -0.5, -cz, 0, {"tuck": 0}), _m(chair, 0.5, -cz, 0, {"tuck": 0}),
			_m(chair, ts.x * 0.5 + cs.x * 0.5 - 0.1, 0, -PI * 0.5, {"tuck": 0})])
	if max_chairs >= 4:
		variants.append([_m(table, 0, 0), _m(chair, -0.45, cz, PI, {"tuck": 0}), _m(chair, 0.45, cz, PI, {"tuck": 0}),
			_m(chair, -0.45, -cz, 0, {"tuck": 0}), _m(chair, 0.45, -cz, 0, {"tuck": 0})])
	variants.append([_m(table, 0, 0), _m(chair, 0, cz, PI, {"tuck": 0}), _m(chair, 0, -cz, 0, {"tuck": 0})])
	var small := [_m("diner_table", 0, 0, 0, {"a": [1.0, 0.7]}), _m(chair, 0, 0.35 + cs.z * 0.5 - 0.1, PI, {"tuck": 0}),
		_m(chair, 0, -(0.35 + cs.z * 0.5 - 0.1), 0, {"tuck": 0})]
	variants.append(small)
	var cands := _free_centres(p)
	for v in variants:
		for yaw in [0.0, PI * 0.5]:
			var g := p.put_try(v, cands, yaw)
			if g.size() > 0:
				p.item_on(g[0], "consumable")
				return g[0]
	return null


## Candidate free-standing centres: room centre first, then a coarse grid ordered by distance from the centre.
static func _free_centres(p: Plan, stepm: float = 0.25) -> Array:
	var c := Vector2(p.room.get_center().x, p.room.get_center().z)
	var out: Array = []
	var x := p.x0 + 0.8
	while x <= p.x1 - 0.8:
		var z := p.z0 + 0.8
		while z <= p.z1 - 0.8:
			out.append(Vector2(x, z))
			z += stepm
		x += stepm
	out.sort_custom(func(a, b): return a.distance_squared_to(c) < b.distance_squared_to(c))
	out.push_front(c)
	return out


static func _bedroom(p: Plan, rustic: bool) -> void:
	p.table = "farm" if rustic else "wild"
	# the bed must not split the room: every placement keeps all free floor reachable from the door with a 0.6 m path
	p.coverage_r = 0.3
	var W := p.room.size.x
	var D := p.room.size.z
	var big := minf(W, D) >= 2.9 and W * D >= 9.0
	var bed := "bed_double" if big else "bed_single"
	var sides := [p.rel("back"), p.rel("left"), p.rel("right")]
	var g := _bed_group(p, bed, sides)
	if g.is_empty() and bed == "bed_double":
		g = _bed_group(p, "bed_single", sides)
	if g.is_empty():
		g = _bed_corner(p)
	# a bedroom needs its bed: in a tiny room with doors on several walls relax the entry corridors for the bed only
	for all in [false, true]:
		if g.size() > 0:
			break
		var removed := p.relax_corridors(all)
		g = _bed_group(p, "bed_single", sides)
		if g.is_empty():
			g = _bed_corner(p)
		p.restore_corridors(removed)
	var walls := p.quiet_walls()
	if p.put_any("wardrobe", walls, "start") == null:
		p.put_any("wardrobe", walls, "end")
	if W * D > 8.0:
		var d := p.put_any("dresser", walls, "any", {}, 1)
		if d != null and not rustic:
			p.put_on(d, "lamp_table", Vector2(-0.3, 0))
	if W * D > 12.0:
		var dk := p.put_group_any([_m("desk", 0, 0), _m("chair", 0.0, spec_size("desk").z - 0.15, PI, {"tuck": 0, "in_clear": true})], walls, "any", {}, 2)
		if dk.size() > 0:
			p.put_on(dk[0], "laptop" if not rustic else "books", Vector2(0, -0.1))
			p.item_on(dk[0], "")
	if W * D > 10.0:
		p.put_any("plant", walls, "end", {}, 3)
	if rustic and W * D > 9.0:
		p.put_any("bookcase", walls, "end", {}, 1)


## Narrow room: single bed with its long side against a wall, headboard in a corner (keeps the floor in one piece).
static func _bed_corner(p: Plan) -> Array:
	var order := [p.rel("back"), p.rel("left"), p.rel("right"), p.rel("front")]
	for s in order:
		for v in [["start", PI * 0.5], ["end", -PI * 0.5]]:
			# no foot clearance: the foot may be close to the other wall, the open long side is the way in
			var g := p.put_group([_m("bed_single", 0, 0, float(v[1]), {"c": 0.0})], s, str(v[0]))
			if g.size() > 0:
				return g
	return []


static func _bathroom(p: Plan) -> void:
	p.table = "hospital"
	var walls := p.quiet_walls()
	var long_w: Array = walls.duplicate()
	long_w.sort_custom(func(a, b): return p.wall_len(a) > p.wall_len(b))
	# the toilet is essential: place it first (a tub placed first could take the only wall the door corridor leaves)
	var wc: Node3D = null
	for s in walls:
		wc = p.put("toilet", s, "any")
		if wc != null:
			break
	# tub along a long wall into a corner, else a shower cubicle in a corner
	var tub := p.put("bathtub", long_w[0], "start") if p.wall_len(long_w[0]) >= 1.85 else null
	if tub == null and p.wall_len(long_w[0]) >= 1.85:
		tub = p.put("bathtub", long_w[0], "end")
	if tub == null:
		for s in walls:
			if p.put("shower", s, "start") != null:
				break
	var v: Node3D = null
	for s in walls:
		v = p.put("vanity", s, "any")
		if v != null:
			_wall_mount(p, v, "mirror")
			break
	# last resort in a tiny bathroom whose entry corridor eats the free wall: relax the corridors for the toilet (the
	# 1.2 m door zone stays), like the bed of a tiny bedroom
	for all in [false, true]:
		if wc != null:
			break
		var removed := p.relax_corridors(all)
		for s in walls:
			wc = p.put("toilet", s, "any")
			if wc != null:
				break
		p.restore_corridors(removed)
	if p.room.size.x * p.room.size.z > 6.0:
		for s in walls:
			if p.put("washer", s, "end") != null:
				break
	if v != null:
		p.item_on(v, "medical", Vector2(0.3, 0.1))


static func _hotel_room(p: Plan) -> void:
	p.table = "wild"
	var W := p.room.size.x
	var D := p.room.size.z
	var back := p.rel("back")
	# bathroom corner: partition walls closing off a 2.0 x 2.2 m corner on the front wall side (next to the entry,
	# like a real hotel room), only when the room is big enough
	if W * D >= 18.0 and minf(W, D) >= 3.4:
		_bath_corner(p)
	var sides := [back, p.rel("left"), p.rel("right")]
	var g := _bed_group(p, "bed_hotel", sides)
	if g.size() > 0:
		var bed: Node3D = g[0]
		# TV on the wall the bed faces
		var face := p.side_facing(Vector2(sin(bed.rotation.y), cos(bed.rotation.y)))
		var tv := p.put("tv_cabinet", face, "center")
		if tv == null:
			tv = p.put("tv_cabinet", face, "any")
		if tv == null:
			tv = p.put("side_table", face, "any")
		if tv == null:
			tv = p.put_any("tv_cabinet", [p.rel("left"), p.rel("right")], "any")
		if tv != null:
			p.put_on(tv, "tv", Vector2(0, -0.1))
	var walls := p.quiet_walls()
	if p.put_any("wardrobe", walls, "start") == null:
		p.put_any("wardrobe", walls, "end")
	var dk := p.put_group_any([_m("desk", 0, 0), _m("office_chair", 0.0, spec_size("desk").z - 0.2, PI, {"tuck": 0, "in_clear": true})], walls, "any", {}, 1)
	if dk.size() > 0:
		p.put_on(dk[0], "lamp_table", Vector2(0.4, -0.2))
		p.item_on(dk[0], "")
	if W * D > 16.0:
		for s in walls:
			if p.put("armchair", s, "end") != null:
				break
	p.floor_items(1)


## Partitioned en-suite in the corner beside the main door: toilet, vanity + mirror, shower.
static func _bath_corner(p: Plan) -> void:
	var front := p.rel("front")
	# choose the front-wall corner farther from the main door; width adapts to the space beside the door
	var dpos: Vector2 = p.doors[0]["wall"]
	var L := p.wall_len(front)
	var t_door: float = p.wall_t(front, dpos)
	var at_start := t_door > L * 0.5
	var room_w: float = (t_door if at_start else L - t_door) - Plan.DOOR_W * 0.5 - 0.1
	var bw := minf(2.1, room_w)
	if bw < 1.4:
		return
	# deep enough for the shower + toilet + basin row along the outer side wall (2.47 m)
	var bd := 2.6
	if p.wall_len(p.rel("left")) < bd + 2.6:
		return
	var t0 := 0.0 if at_start else L - bw
	var o := p.wall_point(front, t0)
	var yaw := p.side_yaw(front)
	var along := Plan.rot2(Vector2(1, 0), yaw)
	var inn := Plan.rot2(Vector2(0, 1), yaw)
	var hh := minf(2.3, p.H - 0.05)
	# side wall (perpendicular to front wall) and inner wall (parallel) with an 0.8 m doorway at the room side
	var side_x := bw if at_start else 0.0
	var sidec := o + along * side_x + inn * (0.035 + (bd - 0.04) * 0.5)
	var inner_len := bw - 0.9
	var innerc := o + along * (inner_len * 0.5 + 0.035 if at_start else bw - inner_len * 0.5 - 0.035) + inn * (bd + 0.05)
	inner_len -= 0.04
	var a := p.try_group([_m("partition", 0, 0, 0, {"a": [bd - 0.04, hh]})], sidec, yaw + PI * 0.5, {})
	if a.is_empty():
		return
	var b := p.try_group([_m("partition", 0, 0, 0, {"a": [inner_len, hh]})], innerc, yaw, {})
	if b.is_empty():
		p.remove(a)
		return
	# contents restricted to the bathroom rectangle
	var r0 := o
	var r1 := o + along * bw + inn * bd
	p.bounds_override = Rect2(Vector2(minf(r0.x, r1.x), minf(r0.y, r1.y)), Vector2(absf(r1.x - r0.x), absf(r1.y - r0.y)))
	var side_wall := p.nearest_side(o + along * (0.0 if at_start else bw) + inn * 1.0)
	var nw := {"no_walk": true}
	# preferred: shower, toilet, basin in one row along the outer side wall, shower in the front corner
	var corner := p.wall_point(front, 0.0 if at_start else L)
	var tc := p.wall_t(side_wall, corner)
	var ss := spec_size("shower")
	var ts := spec_size("toilet")
	var vs := spec_size("vanity_plain")
	var dir := 1.0 if tc < 0.5 else -1.0
	var cc := {"c": 0.25}
	var row := [_m("shower", dir * ss.x * 0.5, 0, 0, cc), _m("toilet", dir * (ss.x + 0.05 + ts.x * 0.5), 0, 0, cc),
		_m("vanity_plain", dir * (ss.x + ts.x + 0.1 + vs.x * 0.5), 0, 0, cc)]
	var rg := p.put_group(row, side_wall, tc, {"no_walk": true, "slide": false})
	if rg.size() > 0:
		_wall_mount(p, rg[2], "mirror")
		p.bounds_override = Rect2()
		return
	p.put("shower", front, "start" if at_start else "end", {"no_walk": true})
	var v := p.put("vanity_plain", front, "any", nw)
	if v == null:
		v = p.put("vanity_plain", side_wall, "any", nw)
	if v != null:
		_wall_mount(p, v, "mirror")
	if p.put("toilet", side_wall, "any", nw) == null:
		p.put("toilet", front, "any", nw)
	p.bounds_override = Rect2()


static func _corridor(p: Plan) -> void:
	p.table = "wild"
	var W := p.room.size.x
	var D := p.room.size.z
	var narrow := minf(W, D)
	var longs := ["N", "S"] if W >= D else ["W", "E"]
	var ends := ["W", "E"] if W >= D else ["N", "S"]
	if narrow >= 1.9:
		var n := int(maxf(W, D) / 6.0)
		for i in n:
			var s: String = longs[i % 2]
			var t := (i + 0.5) * maxf(W, D) / n
			var g := p.put_group([_m("side_table", 0, 0)], s, t, {"slide": true})
			if g.size() > 0:
				p.put_on(g[0], "lamp_table", Vector2(0.3, 0))
				if p.rng.randf() < 0.5:
					p.item_on(g[0], "")
	for s in ends:
		p.put("plant", s, "start")


static func _hotel_lobby(p: Plan) -> void:
	p.table = "wild"
	var back := p.rel("back")
	_reception(p, back, "hotel")
	# lounge: sofa + armchairs + coffee table on a rug
	var walls := [p.rel("left"), p.rel("right")]
	for s in walls:
		var ic := {"in_clear": true}
		var g := p.put_group([_m("sofa", 0, 0), _m("coffee_table_glass", 0, 1.25, 0, ic), _m("armchair", -1.55, 1.15, PI * 0.5, ic),
			_m("armchair", 1.55, 1.15, -PI * 0.5, ic)], s, "center")
		if g.is_empty():
			g = p.put_group([_m("sofa", 0, 0), _m("coffee_table_glass", 0, 1.25, 0, ic)], s, "center")
		if g.size() > 0:
			var ct: Node3D = g[1]
			p.put_at([_m("rug", 0, 0)], Vector2(ct.position.x, ct.position.z), ct.rotation.y, {"no_walk": true})
			p.put_on(ct, "books", Vector2(0.2, 0), 0.4)
			p.item_on(ct, "")
	var ctr := Vector2(p.room.get_center().x, p.room.get_center().z)
	if p.room.size.x * p.room.size.z > 50.0:
		p.put_at([_m("rug_round", 0, 0)], ctr, 0.0, {"no_walk": true})
	for s in [p.rel("front"), p.rel("left"), p.rel("right")]:
		p.put("plant", s, "start")
		p.put("plant", s, "end")
	p.put("coat_rack", p.rel("front"), "any")
	p.put("bench_cushion", p.rel("front"), "any")
	p.floor_items(1)


## Reception / front desk: a counter of bar segments parallel to wall `side`, staff space + chair behind it, a
## storage cabinet on the wall behind. kind: hotel / police / hospital.
static func _reception(p: Plan, side: String, kind: String) -> void:
	var L := p.wall_len(side)
	var bw := spec_size("bar").x
	var nseg := clampi(int((L - 2.2 - 2 * spec_size("bar_end").x) / bw), 0, 5)
	if nseg < 1:
		var dk := p.put_group([_m("desk", 0, 0), _m("office_chair", 0, spec_size("desk").z - 0.2, PI, {"tuck": 0, "in_clear": true})], side, "center")
		if dk.size() > 0:
			p.put_on(dk[0], "computer", Vector2(0, -0.3))
			p.item_on(dk[0], "")
		return
	var be := spec_size("bar_end").x
	var bd := spec_size("bar").z
	var ms: Array = []
	var total := nseg * bw + 2 * be
	var gap := 1.1                                       # staff space between counter back and the wall
	for i in nseg:
		ms.append(_m("bar", -total * 0.5 + be + bw * (i + 0.5), gap))
	ms.append(_m("bar_end", -total * 0.5 + be * 0.5, gap))
	ms.append(_m("bar_end", total * 0.5 - be * 0.5, gap))
	# chair behind the counter, facing the room (the counter); storage behind on the wall
	var cab := "file_cabinet" if kind == "police" or kind == "townhall" else ("med_cabinet" if kind == "hospital" else "bookcase_wide")
	ms.append(_m("office_chair", 0.0, gap - 0.75, 0.0))
	var cabs := spec_size(cab)
	ms.append(_m(cab, total * 0.5 - cabs.x * 0.5, 0.0))
	var g := p.put_group(ms, side, "center", {})
	if g.is_empty():
		g = p.put_group(ms, side, "any", {})
	if g.is_empty():
		ms.pop_back()
		g = p.put_group(ms, side, "any", {})
	if g.is_empty():
		# fewer counter segments, then the side walls
		for wall in [side, p.rel("left"), p.rel("right")]:
			for ns in range(nseg - 1, 0, -1):
				var ms2: Array = []
				var tot2 := ns * bw + 2 * be
				for i in ns:
					ms2.append(_m("bar", -tot2 * 0.5 + be + bw * (i + 0.5), gap))
				ms2.append(_m("bar_end", -tot2 * 0.5 + be * 0.5, gap))
				ms2.append(_m("bar_end", tot2 * 0.5 - be * 0.5, gap))
				ms2.append(_m("office_chair", 0.0, gap - 0.75, 0.0))
				g = p.put_group(ms2, wall, "any", {})
				if g.size() > 0:
					break
			if g.size() > 0:
				break
	if g.is_empty():
		return
	# counter top: computer (+ register/bell); loot
	p.put_on(g[0], "computer", Vector2(0, 0), PI)
	if kind == "hotel" and g.size() > 1:
		p.put_on(g[1], "books", Vector2(0, 0))
	p.item_on(g[min(1, g.size() - 1)], "")


static func _front_desk_lobby(p: Plan, kind: String) -> void:
	p.table = "wild" if kind == "townhall" else kind
	var back := p.rel("back")
	_reception(p, back, kind)
	# waiting seating along the side walls facing the room centre
	var seat := "bench" if kind == "police" else "chair_modern"
	for s in [p.rel("left"), p.rel("right")]:
		if seat == "bench":
			p.put("bench", s, "center")
			p.put("bench", s, "any")
		else:
			var ms: Array = []
			var cw := spec_size(seat).x + 0.08
			var n := clampi(int(p.wall_len(s) * 0.5 / cw), 2, 6)
			for i in n:
				ms.append(_m(seat, (i - (n - 1) * 0.5) * cw, 0))
			if p.put_group(ms, s, "center").is_empty():
				p.put_group(ms.slice(0, 2), s, "any")
	if kind == "hospital" and p.room.size.x * p.room.size.z > 20.0:
		var ct := _free_centres(p)
		var g := p.put_try([_m("coffee_table", 0, 0)], ct, 0.0)
		if g.size() > 0:
			p.put_on(g[0], "books", Vector2(0.2, 0))
	if kind == "hospital":
		p.put("wheelchair", p.rel("front"), "any")
	_wall_board(p, [p.rel("left"), p.rel("right"), p.rel("front")])
	var n_plants := 0
	for s in [p.rel("front"), p.rel("left"), p.rel("right"), p.rel("back")]:
		for mode in ["end", "start"]:
			if p.put("plant", s, mode) != null:
				n_plants += 1
				if kind != "townhall" or n_plants >= 4:
					break
		if n_plants > 0 and (kind != "townhall" or n_plants >= 4):
			break
	p.put("trash", p.rel("front"), "start")


static func _wall_board(p: Plan, sides: Array) -> void:
	for s in sides:
		if p.put("notice_board", s, "center", {"no_walk": true}) != null:
			return


## Offices vary by size and use: a single-desk office, a small shared office, an open-plan office or a manager's
## office with a meeting table. Desks are capped by floor area (~1 per 9 m2, never more than 6).
static func _office(p: Plan, tbl: String) -> void:
	p.table = tbl
	var W := p.room.size.x
	var D := p.room.size.z
	var area := W * D
	var walls := p.quiet_walls()
	var desk := "desk_steel" if tbl == "police" or tbl == "warehouse" else "desk"
	var ds := spec_size(desk)
	var cap := clampi(int(area / 9.0), 1, 6)
	var style := "single"
	if area >= 25.0:
		style = "open" if p.rng.randf() < 0.6 else "manager"
	elif area >= 12.0:
		style = "small"
	var n_desks := 1
	match style:
		"small":
			n_desks = mini(cap, p.rng.randi_range(2, 3))
		"open":
			n_desks = cap
		"manager":
			n_desks = mini(cap, 2)
	var placed := 0
	var desk_nodes: Array = []
	for s in walls:
		if placed >= n_desks:
			break
		for k in 2:
			var g := p.put_group([_m(desk, 0, 0), _m("office_chair", 0, ds.z - 0.2, PI, {"tuck": 0, "in_clear": true})], s, "any")
			if g.is_empty():
				break
			desk_nodes.append(g[0])
			placed += 1
			if placed >= n_desks:
				break
	if placed < n_desks and minf(W, D) >= 5.0:
		var pair := [_m(desk, 0, -ds.z * 0.5, PI), _m(desk, 0, ds.z * 0.5, 0.0),
			_m("office_chair", 0, -ds.z - 0.45, 0.0, {"tuck": 0}), _m("office_chair", 0, ds.z + 0.45, PI, {"tuck": 1})]
		var cands := _free_centres(p, 0.5)
		for k in 2:
			if placed + 2 > n_desks:
				break
			var g := p.put_try(pair, cands, 0.0 if W >= D else PI * 0.5)
			if g.is_empty():
				break
			desk_nodes.append(g[0])
			desk_nodes.append(g[1])
			placed += 2
	for i in desk_nodes.size():
		var d: Node3D = desk_nodes[i]
		p.put_on(d, "computer", Vector2(0.1, -0.3))
		p.put_on(d, "keyboard", Vector2(0.1, 0.2))
		if i % 2 == 0:
			p.item_on(d, "ammo" if tbl == "police" else "", Vector2(-0.35, 0.1))
	# meeting table for the bigger offices (open plan: small round table; manager: proper meeting table)
	if style == "manager" or (style == "open" and area >= 30.0):
		_dining(p, "table", "chair_modern", 6 if style == "manager" else 4)
	elif style == "small" and p.rng.randf() < 0.5:
		_dining(p, "table", "chair_modern", 2)
	# storage
	var nc := clampi(int(area / 12.0), 1, 3)
	for i in nc:
		if p.put_any("file_cabinet", walls, "any", {}, i) == null:
			break
	if tbl == "police":
		p.put("evidence_cabinet", walls[0], "any")
	if tbl == "warehouse":
		var sh := p.put("steel_shelf", walls[1 % walls.size()], "any")
		if sh != null:
			_stock_shelf(p, sh, ["box_s", "box_open_s"])
		var st := p.put("side_table", walls[2 % walls.size()], "any")
		if st != null:
			p.put_on(st, "coffee_machine", Vector2(-0.3, 0))
	else:
		p.put_any("bookcase", walls, "any", {}, 1)
		if style == "manager":
			p.put_any("bookcase_wide", walls, "any", {}, 2)
			p.put_any("armchair", walls, "any", {}, 3)
	if style == "open":
		p.put_any("whiteboard", walls, "center", {"no_walk": true, "a": [1.8, 1.0]}, 1)
	_wall_board(p, walls)
	p.put("coat_rack", p.rel("front"), "start")
	p.put("trash", walls[0], "end")
	var n_plants := 1 if area < 15.0 else (2 if area < 35.0 else 3)
	var got := 0
	for s in walls:
		for mode in ["end", "start"]:
			if got < n_plants and p.put("plant", s, mode) != null:
				got += 1


## Cardboard boxes on the shelves of a steel shelf (visual only, no collision; inside the shelf's own box).
static func _stock_shelf(p: Plan, shelf: Node3D, keys: Array) -> void:
	var model := shelf.get_node_or_null("ModelRoot")
	var tops: Array = model.get_meta("shelves", [0.13, 0.7, 1.27, 1.83]) if model != null else [0.13, 0.7, 1.27, 1.83]
	var sz: Vector3 = shelf.get_meta("size")
	for li in 3:
		var y: float = tops[li]
		var n := p.rng.randi_range(1, 2)
		for k in n:
			var key: String = keys[p.rng.randi_range(0, keys.size() - 1)]
			var bs := spec_size(key)
			if y + bs.y > tops[li + 1] - 0.03:
				continue
			var m := make_model(key)
			if m == null:
				continue
			m.name = "Stock_%d_%d" % [li, k]
			var span := maxf(sz.x - bs.x - 0.1, 0.0)
			m.position = Vector3((-0.5 + k) * span * 0.5 if n == 2 else p.rng.randf_range(-0.25, 0.25) * span, y, 0)
			m.rotation.y = p.rng.randf_range(-0.15, 0.15)
			shelf.add_child(m)


static func _police_cells(p: Plan) -> void:
	p.table = "police"
	# cells along the wall whose cell zone holds no door; corridor in front of the bars
	var cell_d := clampf(minf(p.room.size.x, p.room.size.z) - 1.8, 2.25, 2.7)
	var best := ""
	for s in p.quiet_walls():
		var bad := false
		for d in p.doors:
			var dp: Vector2 = d["wall"]
			var dist := absf(dp.x - p.x0) if s == "W" else absf(dp.x - p.x1) if s == "E" else absf(dp.y - p.z0) if s == "N" else absf(dp.y - p.z1)
			if dist < cell_d + 1.3:
				bad = true
		var depth := p.wall_len("N" if s == "W" or s == "E" else "W")
		if not bad and depth >= cell_d + 1.4 and (best == "" or p.wall_len(s) > p.wall_len(best)):
			best = s
	if best == "":
		# holding room fallback: benches along the walls
		for s in p.quiet_walls():
			p.put("bench", s, "center")
		return
	var L := p.wall_len(best)
	var n := clampi(int(L / 2.4), 1, 6)
	var cw := (L - 0.06) / n
	var hh := minf(2.4, p.H - 0.06)
	var yaw := p.side_yaw(best)
	for i in n:
		var t0 := 0.03 + i * cw
		# partition between cells (not at the outer walls)
		if i > 0:
			var o := p.wall_point(best, t0)
			p.try_group([_m("partition", 0, 0, PI * 0.5, {"a": [cell_d - 0.04, hh]})], o + Plan.rot2(Vector2(0, 0.035 + (cell_d - 0.04) * 0.5), yaw), yaw, {"no_walk": true})
		# bars with an open 0.9 m doorway (door swung open)
		var door_w := 0.9
		var left_len := 0.3
		var right_len := cw - left_len - door_w - 0.12
		var bo := p.wall_point(best, t0 + 0.06)
		var zc := cell_d + 0.05
		p.try_group([_m("cell_bars", left_len * 0.5, zc, 0, {"a": [left_len, hh, left_len * 0.5, 0.0]})], bo, yaw, {"no_walk": true})
		p.try_group([_m("cell_bars", left_len + door_w + right_len * 0.5, zc, 0, {"a": [right_len, hh, -right_len * 0.5, 0.0]})], bo, yaw, {"no_walk": true})
		# cell furniture: cot along a side, steel toilet in the back corner
		p.bounds_override = Rect2()
		var cell_rect_o := p.wall_point(best, t0)
		var c1 := cell_rect_o + Plan.rot2(Vector2(cw, cell_d), yaw)
		p.bounds_override = Rect2(Vector2(minf(cell_rect_o.x, c1.x), minf(cell_rect_o.y, c1.y)), Vector2(absf(c1.x - cell_rect_o.x), absf(c1.y - cell_rect_o.y))).grow(-0.04)
		var cs := spec_size("cot")
		p.try_group([_m("cot", cw - 0.12 - cs.x * 0.5 - (0.06 if i < n - 1 else 0.0), cs.z * 0.5 + 0.07, 0)], cell_rect_o, yaw, {"no_walk": true, "ignore_keeps": true})
		var ts := spec_size("toilet_steel")
		p.try_group([_m("toilet_steel", 0.16 + ts.x * 0.5 + (0.06 if i > 0 else 0.0), ts.z * 0.5 + 0.07, 0)], cell_rect_o, yaw, {"no_walk": true, "ignore_keeps": true})
		p.bounds_override = Rect2()
	# corridor side: a bench and the guard desk if it fits
	var front := p.opposite(best)
	p.put("bench", front, "any")
	var dk := p.put_group([_m("desk_steel", 0, 0), _m("office_chair", 0, spec_size("desk").z - 0.2, PI, {"tuck": 0, "in_clear": true})], front, "any")
	if dk.size() > 0:
		p.put_on(dk[0], "computer", Vector2(0, -0.3))
		p.item_on(dk[0], "ammo")


static func _armory(p: Plan) -> void:
	p.table = "police"
	var walls := p.quiet_walls()
	# one rifle rack + one gun cabinet per wall first, then ammo crates, then more racks where space remains
	for s in walls:
		p.put("gun_rack", s, "any", {"a": [5]})
		p.put("gun_cabinet", s, "any")
	for k in 2:
		var g := p.put_any("ammo_crate", walls, "any", {}, k)
		if g != null:
			p.item_on(g, "ammo")
	var sh := p.put_any("steel_shelf", walls, "any", {}, 1)
	if sh != null:
		_stock_shelf(p, sh, ["box_s"])
	for s in walls:
		p.put("gun_rack", s, "any", {"a": [5]})
	var t := p.put_try([_m("desk_steel", 0, 0)], _free_centres(p, 0.5), 0.0)
	if t.size() > 0:
		p.item_on(t[0], "ammo")
		p.item_on(t[0], "weapon")


static func _ward(p: Plan, er: bool) -> void:
	p.table = "hospital"
	var W := p.room.size.x
	var D := p.room.size.z
	var bs := spec_size("bed_hospital")
	var slot := 2.5
	var long_sides := ["N", "S"] if W >= D else ["W", "E"]
	var short_depth := minf(W, D)
	var rows := 2 if short_depth >= 2 * (bs.z + 0.05) + 1.6 else 1
	var max_beds := 3 if er else 999
	var placed := 0
	var rh := minf(2.15, p.H - 0.08)
	for ri in rows:
		var s: String = long_sides[ri]
		var L := p.wall_len(s)
		var nslots := int((L - 0.4) / slot)
		var start := (L - nslots * slot) * 0.5
		for i in nslots:
			if placed >= max_beds:
				break
			var t := start + (i + 0.5) * slot
			var ms := [_m("bed_hospital", 0, 0), _m("nightstand_white", bs.x * 0.5 + 0.32, 0),
				_m("iv_stand", -(bs.x * 0.5 + 0.3), 0.2)]
			var g := p.put_group(ms, s, t, {"slide": false})
			if g.is_empty():
				g = p.put_group(ms.slice(0, 2), s, t, {"slide": false})
			if g.is_empty():
				continue
			placed += 1
			p.item_on(g[1], "medical")
			# privacy curtain on the slot boundary (both for ER bays), hanging from a ceiling rail
			for sx in ([-1.0, 1.0] if i == 0 else [1.0]):
				var cl := bs.z + 0.3
				p.put_group([_m("curtain", sx * slot * 0.5, 0.0, PI * 0.5, {"a": [cl, rh]})], s, t, {"slide": false, "no_walk": true})
	var walls := p.quiet_walls()
	p.put("med_cabinet", walls[-1], "any")
	if er:
		p.put("med_cabinet", walls[-1], "any")
		var cart := p.put("crash_cart", walls[-2] if walls.size() > 1 else walls[0], "any")
		if cart != null:
			p.put_on(cart, "defib", Vector2(0, 0))
		var dk := p.put_group([_m("desk", 0, 0), _m("office_chair", 0, spec_size("desk").z - 0.2, PI, {"tuck": 0, "in_clear": true})], walls[-1], "any")
		if dk.size() > 0:
			p.put_on(dk[0], "computer", Vector2(0, -0.3))
	p.put("wheelchair", p.rel("front"), "any")
	p.put("trash", walls[0], "end")


static func _pharmacy(p: Plan) -> void:
	p.table = "hospital"
	var back := p.rel("back")
	# dispensing counter with checkout near the front, shelves of boxed medicine along the walls
	for s in [p.rel("left"), p.rel("right")]:
		if p.put("checkout", s, "start") != null:
			break
	for k in 2:
		p.put_any("med_cabinet", [back, p.rel("left"), p.rel("right")], "any")
	for s in [back, p.rel("left"), p.rel("right")]:
		for k in 4:
			if p.put("wall_shelf", s, "any") == null:
				break
	if p.room.size.x * p.room.size.z > 30.0:
		var g := p.put_try([_m("gondola_boxes", 0, 0)], _free_centres(p, 0.5), 0.0 if p.long_axis_x() else PI * 0.5)
		if g.size() > 0:
			p.item_on(g[0], "medical")
	p.floor_items(1, "medical")


static func _shop(p: Plan, mode: String) -> void:
	p.table = "gas_station"
	var W := p.room.size.x
	var D := p.room.size.z
	var back := p.rel("back")
	var front := p.rel("front")
	# coolers along the back wall
	var n_cool := 0
	var cool_max := 2 if mode == "gas" else (6 if mode == "grocery" else 0)
	for k in cool_max:
		if p.put("cooler", back, "start") != null:
			n_cool += 1
	# checkout near the entrance on the front wall (customer side faces into the shop)
	var n_check := 1 if mode != "grocery" else clampi(int(p.wall_len(front) / 4.0), 1, 4)
	for k in n_check:
		var placed := false
		for s in ([front] if mode == "grocery" else [front, p.rel("left"), p.rel("right")]):
			var c := p.put("checkout", s, "any", {"off": 0.9})
			if c != null:
				placed = true
				break
		if not placed:
			break
	# wall shelves on side walls
	for s in [p.rel("left"), p.rel("right")]:
		var cap := 6 if mode != "gas" else 3
		for k in cap:
			if p.put("wall_shelf", s, "any") == null:
				break
	# gondola rows in the middle: double-sided shelves in lines along the depth with 1.3 m aisles
	var gs := spec_size("gondola_boxes")
	var axis_x := p.wall_len(back) >= 4.0
	var row_yaw := p.side_yaw(back) + PI * 0.5
	var along := Plan.rot2(Vector2(1, 0), p.side_yaw(back))
	var inward := Plan.rot2(Vector2(0, 1), p.side_yaw(back))
	var bw := p.wall_len(back)
	var depth := p.wall_len(p.rel("left"))
	var back_o := p.wall_point(back, 0.0)
	var aisle := 1.3
	var side_band := 1.65                                  # wall shelf + its clearance
	var back_band := 1.95 if n_cool > 0 else 0.6
	var front_band := 2.6
	var row_len := depth - back_band - front_band
	var usable := bw - 2.0 * (spec_size("wall_shelf").z + 0.05)
	var n_rows := maxi(0, int((usable - aisle) / (gs.z + aisle)))
	var x := (bw - (n_rows * gs.z + (n_rows - 1) * aisle)) * 0.5 + gs.z * 0.5
	x += _rows_shift(p, back, x, n_rows, gs.z, aisle, minf(side_band, x - gs.z * 0.5))
	var rows := 0
	for ri in n_rows:
		var n_units := clampi(int(row_len / gs.x), 0, 10)
		if _row_blocks_door(p, back, x, gs.z * 0.5):
			n_units = 0          # keep the aisle straight in from the entrance: no gondola row dead ahead of a door
		if n_units >= 1:
			var ms: Array = []
			for u in n_units:
				ms.append(_m(_pick(p, ["gondola_boxes", "gondola_bags"]), 0, (u - (n_units - 1) * 0.5) * gs.x, PI * 0.5))
			var ctr := back_o + along * x + inward * (back_band + row_len * 0.5)
			var g := p.put_at(ms, ctr, p.side_yaw(back))
			while g.is_empty() and ms.size() > 1:
				ms.pop_back()
				g = p.put_at(ms, ctr, p.side_yaw(back))
			if g.size() > 0:
				rows += 1
				p.item_on(g[0], "consumable")
		x += gs.z + aisle
	# no row fits off the entrance line (narrow shop): one unit parallel to the back wall, out of line with the doors
	if rows == 0 and n_rows >= 1:
		var cands: Array = _free_centres(p, 0.3).filter(func(c): return not _row_blocks_door(p, back, p.wall_t(back, c), gs.x * 0.5))
		var g1 := p.put_try([_m("gondola_boxes", 0, 0)], cands, p.side_yaw(back))
		if g1.size() > 0:
			p.item_on(g1[0], "consumable")
	# a lone row in a narrow shop needs its own band: fall back to one centred unit
	if mode == "grocery":
		for k in 3:
			var key: String = ["produce", "bread_stand", "produce"][k]
			p.put_try([_m(key, 0, 0)], _free_centres(p, 0.4), p.side_yaw(front))
		for k in 2:
			p.put("cart", front, "end")
	if mode == "gas":
		p.put("chest_freezer", p.rel("left"), "any")
		var st := p.put("side_table", p.rel("right"), "any")
		if st != null:
			p.put_on(st, "coffee_machine", Vector2(-0.3, 0))
	p.put("trash", front, "any")
	p.floor_items(1)


static func _warehouse(p: Plan) -> void:
	p.table = "warehouse"
	var front := p.rel("front")
	var back := p.opposite(front)
	var bw := p.wall_len(front)
	var depth := p.wall_len(p.rel("left"))
	var yaw := p.side_yaw(back)
	var along := Plan.rot2(Vector2(1, 0), yaw)
	var inward := Plan.rot2(Vector2(0, 1), yaw)       # from the back wall towards the front (door) wall
	var origin := p.wall_point(back, 0.0)
	var levels := clampi(int((p.H - 0.6) / 1.7), 1, 4)
	var level_h := 1.7
	var lane := 4.0             # forklift lane + staging along the door wall
	var rear := 1.2             # rear walkway
	var row_len := depth - lane - rear
	var nb := int(row_len / 2.7)
	var aisle := 3.0
	var racks: Array = []
	if nb >= 1:
		# single rows against the side walls, double (back-to-back) rows in between
		var xs: Array = []
		var x := 0.03 + 0.55
		xs.append([x, 1])
		x += 0.55 + aisle
		while x + 2.24 + aisle + 1.1 <= bw:
			xs.append([x + 1.12, 2])
			x += 2.24 + aisle
		xs.append([bw - 0.03 - 0.55, 1])
		for row in xs:
			var rx: float = row[0]
			var count: int = row[1]
			for k in count:
				var off: float = rx + (k - 0.5) * 1.12 if count == 2 else rx
				var bays := nb
				while bays >= 1:
					var rl := bays * 2.7
					var ctr := origin + along * off + inward * (rear + rl * 0.5)
					var g := p.put_at([_m("rack", 0, 0, 0, {"a": [bays, levels, level_h]})], ctr, yaw + PI * 0.5 * (1 if k == 0 else -1))
					if g.size() > 0:
						racks.append(g[0])
						break
					bays -= 1
	for r in racks:
		_load_rack(p, r)
	# staging area by the door wall: pallet loads, a stack of empty pallets, drums, hand truck
	var walls := [p.rel("left"), p.rel("right")]
	for key in ["fuel_pallet", "pallet_tarp", "pallet", "load_planks"]:
		var g := p.put_group_any([_m(key, 0, 0)], [front, p.rel("left"), p.rel("right")], "any", {"off": 0.0})
		if g.size() > 0 and key == "pallet":
			var top: Node3D = g[0]
			for k in 4:
				if top == null:
					break
				top = p.put_on(top, "pallet", Vector2.ZERO)
	var ok_drums := 0
	for s in walls:
		var g := p.put_group([_m("fuel_drum", 0, 0), _m("fuel_drum_b", 0.75, 0), _m("fuel_drum", 0.37, 0.62)], s, "end")
		if g.size() > 0:
			ok_drums += 1
			break
	p.put("hand_truck", front, "any")
	for k in 2:
		var g := p.put_group([_m("crate", 0, 0, 0, {"table": "warehouse"})], front, "any")
	p.floor_items(2, "material")


## Pallet loads on the rack levels (2 positions per bay), one in four bay positions left empty.
static func _load_rack(p: Plan, rack: Node3D) -> void:
	var m := rack.get_node_or_null("ModelRoot")
	if m == null:
		m = rack.get_child(0)
	var levels: Array = m.get_meta("levels", [0.0])
	var sz: Vector3 = m.get_meta("size")
	var bays := int(round(sz.x / 2.7))
	var loads := ["load_bricks", "load_planks", "load_textiles", "cartons", "cartons"]
	var n := 0
	for li in levels.size():
		var y: float = levels[li]
		var lh: float = (levels[li + 1] if li + 1 < levels.size() else p.H) - y - 0.12
		for b in bays:
			for k in 2:
				if p.rng.randf() < 0.25:
					continue
				var key: String = loads[p.rng.randi_range(0, loads.size() - 1)]
				var lx := -sz.x * 0.5 + b * 2.7 + 0.72 + k * 1.26
				var ps := spec_size("pallet")
				var top_y := y + 0.01
				if key != "load_textiles":
					var pal := make_model("pallet")
					pal.name = "Pallet_%d" % n
					pal.position = Vector3(lx, top_y, 0)
					rack.add_child(pal)
					top_y += ps.y
				var ksz := spec_size("carton_rack") if key == "cartons" else spec_size(key)
				var stack_h := ksz.y
				if top_y - y + stack_h > lh:
					n += 1
					continue
				if key == "cartons":
					var cs := ksz
					for cx in 2:
						for cz in 2:
							var c := make_model("carton_rack")
							c.name = "Carton_%d_%d" % [n, cx * 2 + cz]
							c.position = Vector3(lx + (cx - 0.5) * (cs.x + 0.01), top_y, (cz - 0.5) * (cs.z + 0.01))
							rack.add_child(c)
				else:
					var mm := make_model(key)
					mm.name = "Load_%d" % n
					mm.position = Vector3(lx, top_y, 0)
					rack.add_child(mm)
				n += 1
				ksz.y = top_y - y + stack_h
				# loose loot only on loads a player can reach (top within ~1.7 m), not on the 4-6 m upper levels
				if y + ksz.y < 1.7 and p.rng.randf() < 0.3:
					var ap := rack.position + Vector3(0, 0, 0)
					var world_off := Plan.rot2(Vector2(lx, 0), rack.rotation.y)
					p.items.append({"pos": Vector3(rack.position.x + world_off.x, rack.position.y + y + ksz.y + 0.02, rack.position.z + world_off.y),
						"category": "material", "item": "scrap" if p.rng.randf() < 0.5 else "planks", "table": "warehouse"})


static func _diner(p: Plan) -> void:
	p.table = "gas_station"
	var back := p.rel("back")
	var front := p.rel("front")
	# counter with stools parallel to the back wall, kitchen line (fridge, stove, counters) behind it
	var L := p.wall_len(back)
	var line := ["fridge_large", "counter_cupboard", "stove", "counter", "counter_drawer"]
	var ms: Array = []
	var x := 0.0
	var tot := 0.0
	for k in line:
		tot += spec_size(k).x
	while tot > L - 1.0 and line.size() > 2:
		tot -= spec_size(line[-1]).x
		line.pop_back()
	for k in line:
		var w := spec_size(k).x
		ms.append(_m(k, x - tot * 0.5 + w * 0.5, 0))
		x += w
	var kitchen := p.put_group(ms, back, "center")
	for n in kitchen:
		var k: String = n.get_meta("piece")
		if k == "counter":
			p.put_on(n, "coffee_machine", Vector2(0, -0.25))
		if k.begins_with("counter"):
			p.item_on(n, "consumable")
	var bar_w := spec_size("bar").x
	var nseg := clampi(int((L - 2.0) / bar_w), 2, 7)
	var bm: Array = []
	var bt := nseg * bar_w
	var gap := spec_size("counter").z + 1.0
	for i in nseg:
		bm.append(_m("bar", -bt * 0.5 + bar_w * (i + 0.5), gap))
	var bar := p.put_group(bm, back, "center")
	if bar.size() > 0:
		p.put_on(bar[0], "coffee_machine", Vector2(0, -0.2), PI)
		# stools on the customer side
		var by: float = bar[0].rotation.y
		var fwd := Vector2(sin(by), cos(by))
		for i in bar.size():
			var b: Node3D = bar[i]
			p.put_at([_m("stool", 0, 0)], Vector2(b.position.x, b.position.z) + fwd * (spec_size("bar").z * 0.5 + 0.3), by + PI)
	# booths against the side walls: bench - table - bench perpendicular to the wall
	var bl := 1.15
	var bb := spec_size("booth", [bl])
	for s in [p.rel("left"), p.rel("right")]:
		var Ls := p.wall_len(s)
		var unit := bb.z * 2 + 0.75 + 0.05
		var n := int((Ls - 1.6) / unit)
		for i in n:
			var t := 0.8 + (i + 0.5) * unit
			var g := p.put_group([
				_m("booth", -(0.375 + bb.z * 0.5), 0, PI * 0.5, {"a": [bl]}),
				_m("diner_table", 0, 0, PI * 0.5, {"a": [1.0, 0.72]}),
				_m("booth", (0.375 + bb.z * 0.5), 0, -PI * 0.5, {"a": [bl]})], s, t, {"slide": false})
			if g.size() > 0:
				p.item_on(g[1], "consumable")
	# free tables with chairs in the middle
	for k in 2:
		var cs := spec_size("chair")
		var g := p.put_try([_m("diner_table", 0, 0, 0, {"a": [0.8, 0.8]}), _m("chair", 0, 0.4 + cs.z * 0.5 - 0.1, PI, {"tuck": 0}),
			_m("chair", 0, -(0.4 + cs.z * 0.5 - 0.1), 0, {"tuck": 0})], _free_centres(p, 0.5), 0.0)
	p.put("trash", front, "any")


static func _church(p: Plan) -> void:
	p.table = "church"
	var front := p.rel("front")
	var back := p.opposite(front)
	var W := p.wall_len(back)
	var depth := p.wall_len(p.rel("left"))
	var yaw_back := p.side_yaw(back)          # model front facing away from the back wall (toward the door)
	var along := Plan.rot2(Vector2(1, 0), yaw_back)
	var inward := Plan.rot2(Vector2(0, 1), yaw_back)
	var o := p.wall_point(back, 0.0)
	var mid := o + along * (W * 0.5)
	# sanctuary: cross on the back wall, altar in front of it (priest stands between), candles, lectern
	var cross := p.try_group([_m("cross", 0, 0, 0, {"a": [minf(2.0, p.H - 1.4)]})], mid + inward * 0.07, yaw_back, {"no_walk": true})
	var alt := p.try_group([_m("altar", 0, 0)], mid + inward * 1.6, yaw_back)
	if alt.size() > 0:
		p.put_on(alt[0], "candles", Vector2(-0.35, 0))
		p.put_on(alt[0], "candles", Vector2(0.35, 0))
		p.item_on(alt[0], "", Vector2(0, 0))
	# lectern to one side, reader facing the congregation (its +Z reader side toward the altar)
	p.try_group([_m("lectern", 0, 0)], mid + along * minf(W * 0.3, 2.2) + inward * 2.4, yaw_back + PI)
	for sx in [-1.0, 1.0]:
		p.try_group([_m("candle_stand", 0, 0)], mid + along * sx * 1.35 + inward * 1.6, yaw_back)
	# pews: two blocks either side of a centre aisle, all FACING THE ALTAR (pew front +Z turned toward the back wall)
	var pew_yaw := yaw_back + PI
	var centre_aisle := 1.5
	var side_aisle := 0.9
	var block := minf((W - centre_aisle - 2 * side_aisle) * 0.5, 4.5)
	var pd := spec_size("pew", [block]).z if block > 1.0 else 0.0
	var first := 3.4
	var pitch := 0.95
	var last := depth - 2.0
	var n := 0
	if block >= 1.2:
		var z := first
		while z + pd * 0.5 <= last:
			for sx in [-1.0, 1.0]:
				var c: Vector2 = mid + along * sx * (centre_aisle * 0.5 + block * 0.5) + inward * z
				p.try_group([_m("pew", 0, 0, 0, {"a": [block]})], c, pew_yaw)
			z += pitch
			n += 1
	# donation box beside the main door, inside
	p.put("donation_box", front, "any")
	p.floor_items(1)


static func _barn(p: Plan) -> void:
	p.table = "barn"
	var walls := p.quiet_walls()
	var longest: String = walls[0]
	for s in walls:
		if p.wall_len(s) > p.wall_len(longest):
			longest = s
	# stalls along the longest quiet wall: partitions every 3 m, 3 m deep, each with a hay bale and a bucket
	var L := p.wall_len(longest)
	var sd := 3.0
	var deep := p.wall_len("N" if longest == "W" or longest == "E" else "W")
	if deep >= sd + 2.5:
		var n := clampi(int((L - 1.0) / 3.0), 0, 6)
		var start := (L - n * 3.0) * 0.5
		for i in n + 1:
			var t := start + i * 3.0
			p.put_group([_m("stall", 0, 0, 0, {"a": [sd]})], longest, t, {"slide": false})
		for i in n:
			var t := start + (i + 0.5) * 3.0
			var g := p.put_group([_m("hay_b", 0.6, 0, PI * 0.5), _m("bucket", -0.7, 0.0)], longest, t, {"slide": false})
			# keep the stall floor free of anything else (workbench, barrels...)
			var a0 := p.wall_point(longest, t - 1.45)
			var a1 := p.wall_point(longest, t + 1.45) + p.side_normal(longest) * sd
			p.keeps.append({"r": Rect2(Vector2(minf(a0.x, a1.x), minf(a0.y, a1.y)), Vector2(absf(a1.x - a0.x), absf(a1.y - a0.y))), "group": -3})
	# hay stack in a corner of another wall: bales 2-3 high
	for s in walls:
		if s == longest:
			continue
		var base := p.put_group([_m("hay", -0.47, 0), _m("hay", 0.47, 0), _m("hay", -0.47, 0.62), _m("hay", 0.47, 0.62)], s, "start")
		if base.size() > 0:
			for i in base.size():
				var t1 := p.put_on(base[i], "hay", Vector2.ZERO, 0.0)
				if t1 != null and i < 2 and p.H > 2.0:
					p.put_on(t1, "hay_b", Vector2.ZERO, 0.0)
			break
	# tractor parked facing out of the biggest door, if there is room
	_vehicle(p, "tractor")
	# work corner: workbench + tools on a pegboard, barrels
	for s in walls:
		var wb := p.put("workbench", s, "any")
		if wb != null:
			_pegboard_over(p, wb)
			p.item_on(wb, "material")
			break
	for s in walls:
		if p.put_group([_m("barrel_wood", 0, 0), _m("barrel_wood", 0.75, 0)], s, "end").size() > 0:
			break
	for s in walls:
		if p.put("crate", s, "any") != null:
			break
	p.put("planks", walls[-1], "any")
	p.floor_items(1, "material")


## Pegboard with hung tools on the wall above a bench (no floor footprint).
static func _pegboard_over(p: Plan, bench: Node3D) -> void:
	var bs: Vector3 = bench.get_meta("size")
	var w := clampf(bs.x, 1.0, 1.8)
	var yaw := bench.rotation.y
	var fwd := Vector2(sin(yaw), cos(yaw))
	var c := Vector2(bench.position.x, bench.position.z) - fwd * (bs.z * 0.5 - 0.03)
	var g := p.try_group([_m("pegboard", 0, 0, 0, {"a": [w], "y": maxf(1.05, bs.y + 0.25)})], c, yaw, {"no_walk": true})
	if g.is_empty():
		return
	_hang_tools(g[0], w, 0.85, 0.03, 0)


## Hand tools hanging on a board (children of `board`, no collision): one row with tops at `top_y`, `z0` = board face.
static func _hang_tools(board: Node3D, w: float, top_y: float, z0: float, first: int) -> void:
	var tools := ["tool_hammer", "tool_axe", "tool_shovel", "tool_pickaxe", "tool_hoe"]
	var n := int((w - 0.04) / 0.32)
	for i in n:
		var key: String = tools[(i + first) % tools.size()]
		var m := make_model(key)
		if m == null:
			continue
		var ts := spec_size(key)
		m.name = "Hung_%d_%d" % [first, i]
		var y := clampf(top_y - ts.y, 0.02, maxf(top_y - 0.35, 0.02))
		m.position = Vector3(-w * 0.5 + 0.18 + i * 0.32, y, z0 + ts.z * 0.5)
		board.add_child(m)


## Free-standing tool display wall with two rows of hung hand tools.
static func _tool_wall(w: float) -> Node3D:
	var r := Prims.slatwall(w, 2.0)
	var z0: float = r.get_meta("board_z")
	_hang_tools(r, w, 1.75, z0, 0)
	_hang_tools(r, w, 1.0, z0, 2)
	return r


## Reserve a parking spot nose-out in front of a door on the main door's wall (garage / bay / barn door). The vehicle is
## NOT instanced: it is returned in the result's "vehicles" list for the world generator to spawn as a drivable car.
static func _vehicle(p: Plan, key: String) -> bool:
	var vs := spec_size(key)
	for di in p.doors.size():
		var d: Dictionary = p.doors[di]
		# vehicles only drive out through the main door's wall (doors[0] = the bay / garage door); the person doors
		# into side rooms (office, kitchen) must not get a fire truck parked sideways facing them
		if d["side"] != p.main_side() or d.get("vehicle", false):
			continue
		var n := p.side_normal(d["side"])
		var depth := p.wall_len("N" if d["side"] == "W" or d["side"] == "E" else "W")
		if depth < vs.z + 1.6:
			continue
		var w: Vector2 = d["wall"]
		# nose toward the door (drives out): model front +Z toward the wall; small sideways shifts stay within a
		# garage door's width when a person door's corridor clips the straight spot
		var along := Vector2(absf(n.y), absf(n.x))
		for gap in [0.9, 1.3, 1.8]:
			for off in [0.0, 0.35, -0.35, 0.7, -0.7]:
				if p.reserve_vehicle(key, w + n * (gap + vs.z * 0.5) + along * off, atan2(-n.x, -n.y), di):
					d["vehicle"] = true
					return true
	return false


static func _garage(p: Plan, fire: bool) -> void:
	p.table = "warehouse"
	var v := _vehicle(p, "firetruck" if fire else _pick(p, ["car", "car_suv"]))
	if fire:
		if not v:
			v = _vehicle(p, "car_suv")
		for k in p.doors.size() - 1:
			if not _vehicle(p, "firetruck"):
				break
	var walls := p.quiet_walls()
	if fire:
		for s in walls:
			for k in 2:
				p.put("lockers_red", s, "any", {"a": [6]})
		p.put("bench", walls[0], "any")
		for s in walls:
			if p.put("hose_rack", s, "any", {"no_walk": true}) != null:
				break
	for s in walls:
		var wb := p.put("workbench", s, "any")
		if wb != null:
			_pegboard_over(p, wb)
			p.item_on(wb, "material")
			break
	for s in walls:
		if p.put("tool_chest", s, "any") != null:
			break
	for s in walls:
		var sh := p.put("steel_shelf", s, "any")
		if sh != null:
			_stock_shelf(p, sh, ["box_s", "box_open_s"])
			break
	for s in walls:
		var ts := spec_size("tire")
		if p.put_group([_m("tire", -ts.x - 0.01, 0), _m("tire", 0, 0), _m("tire", ts.x + 0.01, 0)], s, "end").size() > 0:
			break
	for s in walls:
		if p.put("fuel_drum", s, "start") != null:
			break
	p.floor_items(1, "material")


static func _generic(p: Plan) -> void:
	p.table = "wild"
	var walls := p.quiet_walls()
	p.put("bookcase", walls[0], "any")
	p.put("file_cabinet", walls[1 % walls.size()], "any")
	_dining(p, "table", "chair", 4)
	p.put("plant", walls[0], "end")
	p.floor_items(1)



# ======================================================================================================== round 4 kinds

## Shelf stock: one product per shelf level, repeated along the board (visual children of the shelf, no collision).
## levels: Array of [catalog key, args] (one per level, bottom first; null = leave empty).
static func _stock_levels(p: Plan, shelf: Node3D, levels: Array) -> void:
	var model := shelf.get_node_or_null("ModelRoot")
	var tops: Array = model.get_meta("shelves", [0.13, 0.7, 1.27, 1.83]) if model != null else [0.13, 0.7, 1.27, 1.83]
	var sz: Vector3 = shelf.get_meta("size")
	var top_y := shelf.position.y - p.fy
	for li in mini(levels.size(), tops.size()):
		if levels[li] == null:
			continue
		var key: String = levels[li][0]
		var args: Array = levels[li][1]
		var bs := spec_size(key, args)
		var y: float = tops[li]
		var room_above: float = (tops[li + 1] - y - 0.03) if li + 1 < tops.size() else (p.H - top_y - y - 0.08)
		if bs.y > room_above or bs.x > sz.x - 0.04:
			continue
		var n := int((sz.x - 0.06) / (bs.x + 0.03))
		var span := sz.x - 0.06 - bs.x
		for k in n:
			if p.rng.randf() < 0.15:
				continue
			var a2: Array = args
			if key == "paint_can":
				a2 = [_pick(p, ["paint_white", "paint_red", "paint_blue", "paint_green", "paint_yellow"])] if args.is_empty() else args
			var m := make_model(key, a2)
			if m == null:
				continue
			m.name = "Stock_%d_%d" % [li, k]
			var x := -span * 0.5 + (span * k / maxf(n - 1, 1) if n > 1 else span * 0.5)
			m.position = Vector3(x, y, 0.0)
			shelf.add_child(m)


## Double-sided rows of single-sided shelves standing back to back, running from the back wall towards the front with
## `aisle` m between rows. key = shelf catalog key (front +Z), unit = shelf width along the row. Returns the shelves.
static func _shelf_rows(p: Plan, key: String, args: Array, back_band: float, front_band: float, side_band: float, aisle: float) -> Array:
	var back := p.rel("back")
	var ss := spec_size(key, args)
	var pair_w := ss.z * 2 + 0.02
	var bw := p.wall_len(back)
	var depth := p.wall_len(p.rel("left"))
	var along := Plan.rot2(Vector2(1, 0), p.side_yaw(back))
	var inward := Plan.rot2(Vector2(0, 1), p.side_yaw(back))
	var back_o := p.wall_point(back, 0.0)
	var row_len := depth - back_band - front_band
	var usable := bw - 2.0 * side_band
	var n_rows := maxi(0, int((usable + aisle) / (pair_w + aisle)))
	var out: Array = []
	if n_rows < 1 or row_len < ss.x:
		return out
	var x := (bw - (n_rows * pair_w + (n_rows - 1) * aisle)) * 0.5 + pair_w * 0.5
	for ri in n_rows:
		var n_units := clampi(int(row_len / ss.x), 0, 8)
		var ms: Array = []
		for u in n_units:
			var zc := (u - (n_units - 1) * 0.5) * ss.x
			ms.append(_m(key, ss.z * 0.5 + 0.01, zc, PI * 0.5, {"a": args}))
			ms.append(_m(key, -ss.z * 0.5 - 0.01, zc, -PI * 0.5, {"a": args}))
		var ctr := back_o + along * x + inward * (back_band + row_len * 0.5)
		var g := p.put_at(ms, ctr, p.side_yaw(back))
		while g.is_empty() and ms.size() > 2:
			ms.pop_back()
			ms.pop_back()
			g = p.put_at(ms, ctr, p.side_yaw(back))
		out.append_array(g)
		x += pair_w + aisle
	return out


## Along-wall coordinate on wall `side` of the main door when it sits on the opposite wall (aisle alignment), else -1.
static func _door_t_on(p: Plan, side: String) -> float:
	if p.doors.is_empty() or p.main_side() != p.opposite(side):
		return -1.0
	var dw: Vector2 = p.doors[0]["wall"]
	return p.wall_len(side) - p.wall_t(p.main_side(), dw)


## Aisle position for seat rows facing wall `side`: in line with the entrance when it is on the opposite wall and both
## seat blocks keep at least three seats, else the centre.
static func _aisle_t(p: Plan, side: String, aisle_w: float, spacing: float) -> float:
	var L := p.wall_len(side)
	var margin := 0.8 if L >= 5.0 else 0.45
	var at := _door_t_on(p, side)
	if at < 0.0:
		return L * 0.5
	var lb := at - aisle_w * 0.5 - margin
	var rb := L - margin - at - aisle_w * 0.5
	if lb < 3.0 * spacing or rb < 3.0 * spacing:
		return L * 0.5
	return at


## Rows of seats facing wall `side` (blocks either side of an aisle at along-wall `aisle_t`), from `z_first` (m from the
## wall) to the far end. Each seat is placed on its own so a door corridor only removes the seats it touches.
static func _seat_rows(p: Plan, side: String, key: String, z_first: float, aisle_t: float, aisle_w: float, pitch: float,
		spacing: float, max_rows: int = 12) -> int:
	var L := p.wall_len(side)
	var depth := p.wall_len("N" if side == "W" or side == "E" else "W")
	var yaw := p.side_yaw(side)
	var o := p.wall_point(side, 0.0)
	var along := Plan.rot2(Vector2(1, 0), yaw)
	var inward := Plan.rot2(Vector2(0, 1), yaw)
	var cs := spec_size(key)
	var n := 0
	var z := z_first
	var rows := 0
	# side aisles along both walls and a cross aisle at the rear keep every door reachable round the seating
	var margin := 0.8 if L >= 5.0 else 0.45
	while z + cs.z * 0.5 < depth - 1.0 and rows < max_rows:
		var t := margin + spacing * 0.5
		while t < L - margin - spacing * 0.5 + 0.001:
			if absf(t - aisle_t) > aisle_w * 0.5 + cs.x * 0.5:
				if p.put_at([_m(key, 0, 0)], o + along * t + inward * z, yaw + PI).size() > 0:
					n += 1
			t += spacing
		z += pitch
		rows += 1
	return n


static func _public_wc(p: Plan) -> void:
	p.table = "gas_station"
	var back := p.rel("back")
	var L := p.wall_len(back)
	var depth := p.wall_len(p.rel("left"))
	var toilets := 0
	# cubicles along the back wall: toilets 0.95 m apart, laminate side panels, a front panel with an open door leaf
	var cub_d := 1.4
	var cw := 0.95
	var hh := minf(2.0, p.H - 0.1)
	for side in [back, p.rel("left"), p.rel("right")]:
		if toilets > 0:
			break
		var Ls := p.wall_len(side)
		var dps := p.wall_len("N" if side == "W" or side == "E" else "W")
		var n := clampi(int((Ls - 0.1) / cw), 0, 5)
		if dps < cub_d + 1.5:
			continue
		while n >= 2 and toilets == 0:
			var row := n * cw
			var ms: Array = []
			for i in n:
				var xc := -row * 0.5 + (i + 0.5) * cw
				ms.append(_m("toilet", xc, 0))
				# front panel 0.3 m on the left of each cubicle, door gap 0.6 m, door leaf swung in along the right panel
				ms.append(_m("wc_panel", xc - cw * 0.5 + 0.17, cub_d + 0.03, 0, {"a": [0.3, hh], "abs": true}))
				ms.append(_m("wc_panel", xc + cw * 0.5 - 0.08, cub_d - 0.27, PI * 0.5, {"a": [0.56, hh], "abs": true}))
				if i > 0:
					ms.append(_m("wc_panel", xc - cw * 0.5, 0.03 + (cub_d - 0.08) * 0.5, PI * 0.5, {"a": [cub_d - 0.08, hh], "abs": true}))
			# outer side panels where the row does not end at a wall
			ms.append(_m("wc_panel", row * 0.5, 0.03 + (cub_d - 0.08) * 0.5, PI * 0.5, {"a": [cub_d - 0.08, hh], "abs": true}))
			ms.append(_m("wc_panel", -row * 0.5, 0.03 + (cub_d - 0.08) * 0.5, PI * 0.5, {"a": [cub_d - 0.08, hh], "abs": true}))
			var g: Array = []
			for mode in ["start", "end", "any"]:
				g = p.put_group(ms, side, mode)
				if g.is_empty():
					g = p.put_group(ms.slice(0, ms.size() - 1), side, mode)
				if g.is_empty():
					g = p.put_group(ms.slice(0, ms.size() - 2), side, mode)
				if g.size() > 0:
					break
			for w in g:
				if w.get_meta("piece") == "toilet":
					toilets += 1
			if toilets == 0:
				n -= 1
	if toilets == 0:
		# single WC: toilet on a quiet wall
		for s in p.quiet_walls():
			if p.put("toilet", s, "start") != null or p.put("toilet", s, "end") != null:
				toilets = 1
				break
	# basins with a mirror above and a hand dryer or towel dispenser beside them
	var vs := spec_size("vanity_plain")
	var dryer := "hand_dryer" if p.rng.randf() < 0.6 else "towel_dispenser"
	var basins := 0
	var want := 2 if L * depth > 9.0 else 1
	for s in [p.rel("left"), p.rel("right"), p.rel("front"), back]:
		for k in want - basins:
			var g := p.put_group([_m("vanity_plain", 0, 0), _m(dryer, vs.x * 0.5 + 0.3, 0)], s, "any")
			if g.is_empty():
				g = p.put_group([_m("vanity_plain", 0, 0), _m(dryer, -vs.x * 0.5 - 0.3, 0)], s, "any")
			if g.is_empty():
				g = p.put_group([_m("vanity_plain", 0, 0)], s, "any")
			if g.is_empty():
				break
			_wall_mount(p, g[0], "mirror")
			basins += 1
		if basins >= want:
			break
	for s in [p.rel("left"), p.rel("right"), p.rel("front"), back]:
		if p.put("trash", s, "any") != null:
			break


static func _vestry(p: Plan) -> void:
	p.table = "church"
	var walls := p.quiet_walls()
	var area := p.room.size.x * p.room.size.z
	# robes: a tall cupboard and a vestment rail with albs and stoles
	if p.put_any("robe_wardrobe", walls, "start") == null:
		p.put_any("robe_wardrobe", walls, "end")
	if p.put_any("vestment_rack", walls, "any", {"a": [1.4]}, 1) == null:
		p.put_any("vestment_rack", walls, "any", {"a": [1.0]}, 1)
	# the priest's small desk with a chair, a cross above it
	var ds := spec_size("desk")
	var dk := p.put_group_any([_m("desk", 0, 0), _m("chair", 0.0, ds.z - 0.15, PI, {"tuck": 0, "in_clear": true})], walls, "any", {}, 2)
	if dk.size() > 0:
		p.put_on(dk[0], "books", Vector2(-0.3, -0.1))
		p.put_on(dk[0], "lamp_table", Vector2(0.35, -0.3))
		p.item_on(dk[0], "")
		_wall_mount(p, dk[0], "cross_small")
	p.put_any("bookcase", walls, "any", {}, 1)
	# candles, wafers and wine kept in a chest
	var ch := p.put_any("vestry_chest", walls, "any", {}, 3)
	if ch != null:
		p.put_on(ch, "candles", Vector2(0, 0))
	if area > 12.0:
		for s in walls:
			var v := p.put("vanity_plain", s, "any")
			if v != null:
				_wall_mount(p, v, "mirror")
				break
	if area > 16.0:
		p.put_any("robe_wardrobe", walls, "any", {}, 2)
	p.put("coat_rack", p.rel("front"), "start")
	p.floor_items(1)


static func _hardware(p: Plan) -> void:
	p.table = "warehouse"
	var front := p.rel("front")
	var back := p.rel("back")
	var left := p.rel("left")
	var right := p.rel("right")
	# checkout by the entrance
	for s in [front, left, right]:
		if p.put("checkout", s, "any", {"off": 0.9}) != null:
			break
	# lumber / pipe rack along the back wall
	var L := p.wall_len(back)
	var rl := snappedf(clampf(L * 0.5, 2.4, 6.0), 1.2)
	var lumber_ok := false
	while rl >= 2.4 and not lumber_ok:
		lumber_ok = p.put("lumber_rack", back, "center", {"a": [rl]}) != null
		rl -= 1.2
	# tool walls along the side walls
	var n_tw := 0
	for s in [left, right]:
		for k in 4:
			if p.put("tool_wall", s, "any", {"a": [1.2]}) == null:
				break
			n_tw += 1
	if n_tw == 0:
		p.put_any("tool_wall", [back, front], "any", {"a": [1.2]})
	# centre: steel shelving back to back, stocked with paint, buckets, tool boxes and rope
	var shelves := _shelf_rows(p, "steel_shelf", [], 1.75 if lumber_ok else 0.6, 2.9, 1.3, 1.3)
	var stock := [["bucket_s", []], ["paint_can", []], ["toolbox_s", []], ["rope_coil", []]]
	for i in shelves.size():
		var lv: Array = stock.duplicate()
		if i % 2 == 1:
			lv = [["paint_can", []], ["toolbox_s", []], ["paint_can", []], ["bucket_s", []]]
		_stock_levels(p, shelves[i], lv)
	if shelves.size() > 0:
		p.item_on(shelves[0], "material")
	# wall shelving where the tool walls did not fit
	for s in [left, right]:
		for k in 2:
			var sh := p.put("steel_shelf", s, "any")
			if sh == null:
				break
			_stock_levels(p, sh, [["bucket_s", []], ["paint_can", []], ["paint_can", []], ["rope_coil", []]])
	p.put_any("ladders", [back, left, right, front], "any")
	var wb := p.put_any("workbench", [left, right, back, front], "any")
	if wb != null:
		p.put_on(wb, "toolbox_s", Vector2(0.25, 0))
		p.item_on(wb, "material")
	p.put_any("tool_chest", [left, right, back], "any")
	p.put("trash", front, "any")
	p.floor_items(1, "material")


static func _briefing(p: Plan) -> void:
	p.table = "police"
	var back := p.rel("back")
	var board_side := back
	if p.doors_on(back) > 0:
		for s in [p.rel("left"), p.rel("right")]:
			if p.doors_on(s) == 0:
				board_side = s
				break
	var L := p.wall_len(board_side)
	var bw := clampf(L - 2.0, 1.2, 2.4)
	p.put("whiteboard", board_side, "center", {"no_walk": true, "a": [bw, 1.2]})
	# podium beside the board; the speaker side (+Z) faces the board wall, so the speaker faces the room
	var yaw := p.side_yaw(board_side)
	var o := p.wall_point(board_side, 0.0)
	var along := Plan.rot2(Vector2(1, 0), yaw)
	var inward := Plan.rot2(Vector2(0, 1), yaw)
	for t in [L * 0.5 + bw * 0.5 + 0.55, L * 0.5 - bw * 0.5 - 0.55, L * 0.5 + bw * 0.5 + 0.2]:
		if p.put_at([_m("podium", 0, 0)], o + along * t + inward * 1.05, yaw + PI).size() > 0:
			break
	# chairs in rows facing the board, aisle lined up with the entrance when it is on the opposite wall
	var at := _aisle_t(p, board_side, 1.1, 0.56)
	var n := _seat_rows(p, board_side, "chair_modern", 2.3, at, 1.1, 0.95, 0.56)
	if n == 0:
		_seat_rows(p, board_side, "chair_modern", 1.9, at, 0.9, 0.9, 0.55)
	# projector on a small table at the back of the seating, facing the board
	var depth := p.wall_len("N" if board_side == "W" or board_side == "E" else "W")
	var cands: Array = []
	for z in [depth - 0.9, depth - 1.3, 1.9]:
		for dt in [0.0, 1.0, -1.0, 2.0, -2.0]:
			cands.append(o + along * clampf(at + dt, 0.6, L - 0.6) + inward * z)
	var pt := p.put_try([_m("side_table", 0, 0)], cands, yaw + PI)
	if pt.size() > 0:
		p.put_on(pt[0], "projector", Vector2.ZERO, 0.0)
	_wall_board(p, [p.rel("left"), p.rel("right"), p.rel("front")])
	p.put("trash", p.rel("front"), "any")
	p.floor_items(1)


static func _bunks(p: Plan) -> void:
	p.table = "warehouse"
	p.coverage_r = 0.3
	var bunk := p.H >= 2.45 and p.rng.randf() < 0.6
	var bed := "bed_bunk" if bunk else "bed_single"
	var bs := spec_size(bed)
	var fl := spec_size("footlocker")
	var slot := bs.x + 0.7
	var walls := p.quiet_walls()
	walls.sort_custom(func(a, b): return p.doors_on(a) < p.doors_on(b) or (p.doors_on(a) == p.doors_on(b) and p.wall_len(a) > p.wall_len(b)))
	var beds := 0
	var rows: Array = [walls[0]]
	var across := p.wall_len("N" if walls[0] == "W" or walls[0] == "E" else "W")
	if walls.size() > 1 and walls[1] == p.opposite(walls[0]) and across >= 2.0 * (bs.z + fl.z + 0.5) + 1.0:
		rows.append(walls[1])
	elif walls.size() > 1 and walls[1] != p.opposite(walls[0]) and p.wall_len(walls[1]) >= 2.0 * slot + bs.z + 1.0:
		rows.append(walls[1])
	for s in rows:
		var L := p.wall_len(s)
		var n := int((L - 0.1) / slot)
		var start := (L - n * slot) * 0.5
		for i in n:
			var t := start + (i + 0.5) * slot
			var ms := [_m(bed, 0, 0), _m("footlocker", 0, bs.z + 0.04, 0, {"in_clear": true})]
			var g := p.put_group(ms, s, t, {"slide": false})
			if g.is_empty():
				g = p.put_group([ms[0]], s, t, {"slide": false})
			if g.is_empty() and bed == "bed_bunk":
				g = p.put_group([_m("bed_single", 0, 0)], s, t, {"slide": false})
			if g.size() > 0:
				beds += 1
				if g.size() > 1:
					p.item_on(g[1], "")
	if beds == 0:
		_bed_corner(p)
	for s in walls:
		if p.put("lockers_red", s, "any", {"a": [4]}) != null:
			break
	for s in walls:
		if p.put("lockers_red", s, "any", {"a": [3]}) != null:
			break
	_wall_board(p, walls)
	p.put("trash", p.rel("front"), "start")
	p.floor_items(1)


static func _chamber(p: Plan) -> void:
	p.table = "wild"
	var back := p.rel("back")
	var L := p.wall_len(back)
	var depth := p.wall_len(p.rel("left"))
	var yaw := p.side_yaw(back)
	var o := p.wall_point(back, 0.0)
	var along := Plan.rot2(Vector2(1, 0), yaw)
	var inward := Plan.rot2(Vector2(0, 1), yaw)
	var mid := o + along * (L * 0.5)
	# council table parallel to the back wall, councillors between it and the wall facing the public
	var tz := 1.6
	var tl := clampf(snappedf(L - 2.6, 0.5), 2.0, 7.0)
	var table: Array = []
	var cs := spec_size("office_chair")
	while tl >= 2.0 and table.is_empty():
		var ms: Array = [_m("council_table", 0, tz, PI, {"a": [tl]})]
		var nchairs := int(tl / 0.9)
		for i in nchairs:
			ms.append(_m("office_chair", -tl * 0.5 + (i + 0.5) * tl / nchairs, tz - 0.4 - cs.z * 0.5 - 0.02, 0.0))
		table = p.put_at(ms, mid, yaw, {})
		if table.is_empty():
			tl -= 0.5
	if table.size() > 0:
		for i in range(1, table.size(), 2):
			p.item_on(table[0], "", Vector2(-0.4 + 0.8 * float(i) / table.size(), 0.1))
	# flags either side of the council table
	var half := (tl * 0.5 if table.size() > 0 else 1.0) + 0.65
	var cols := ["flag_blue", "flag_red"]
	for k in 2:
		var sx := -1.0 if k == 0 else 1.0
		p.put_at([_m("flag", 0, 0, 0, {"a": [cols[k]]})], mid + along * sx * minf(half, L * 0.5 - 0.5) + inward * 0.35, yaw)
	# lectern facing the council, the speaker's back to the public
	var lz := tz + 0.4 + 1.5
	var pod := p.put_at([_m("podium", 0, 0)], mid + along * 0.9 + inward * lz, yaw)
	if pod.is_empty():
		p.put_at([_m("podium", 0, 0)], mid - along * 0.9 + inward * lz, yaw)
	# public seating rows facing the council, centre aisle lined up with the entrance
	var at := _aisle_t(p, back, 1.3, 0.6)
	_seat_rows(p, back, "chair_modern", lz + 1.3, at, 1.3, 0.95, 0.6)
	for s in [p.rel("front"), p.rel("left"), p.rel("right")]:
		p.put("plant", s, "start")
	_wall_board(p, [p.rel("left"), p.rel("right")])
	p.floor_items(1)


static func _records(p: Plan) -> void:
	p.table = "wild"
	var front := p.rel("front")
	var left := p.rel("left")
	var right := p.rel("right")
	# archive shelving in rows with 1 m aisles, boxes and binders on every level
	var shelves := _shelf_rows(p, "archive_shelf", [1.2], 0.6, 2.6, 1.0, 1.15)
	for sh in shelves:
		_stock_levels(p, sh, [["file_box", []], ["binders", [1.0]], ["file_box", []], ["binders", [1.0]]])
	if shelves.size() > 0:
		p.item_on(shelves[0], "")
	# clerk's desk near the entrance
	var ds := spec_size("desk")
	var dk := p.put_group_any([_m("desk", 0, 0), _m("office_chair", 0, ds.z - 0.2, PI, {"tuck": 0, "in_clear": true})], [front, left, right], "any")
	if dk.size() > 0:
		p.put_on(dk[0], "computer", Vector2(0.1, -0.3))
		p.put_on(dk[0], "keyboard", Vector2(0.1, 0.2))
		p.item_on(dk[0], "")
	# filing cabinets along the walls
	for i in 6:
		if p.put_any("file_cabinet", [left, right, p.rel("back"), front], "any", {}, i) == null:
			break
	for s in [left, right]:
		var sh := p.put("archive_shelf", s, "any", {"a": [1.2]})
		if sh != null:
			_stock_levels(p, sh, [["file_box", []], ["file_box", []], ["binders", [1.0]], ["file_box", []]])
	p.put("trash", front, "any")


static func _commercial_kitchen(p: Plan) -> void:
	p.table = "gas_station"
	var walls := p.quiet_walls()
	var longs: Array = walls.duplicate()
	longs.sort_custom(func(a, b): return p.doors_on(a) < p.doors_on(b) or (p.doors_on(a) == p.doors_on(b) and p.wall_len(a) > p.wall_len(b)))
	var pt_args := [1.2, 0.75]
	var lines := [
		["reach_in", "prep_table", "range", "range", "prep_table", "reach_in_freezer"],
		["reach_in", "prep_table", "range", "prep_table", "reach_in_freezer"],
		["reach_in", "range", "prep_table", "reach_in_freezer"],
		["reach_in", "range", "prep_table"],
		["reach_in", "range"]]
	var line_nodes: Array = []
	var line_side := ""
	for keys in lines:
		var ms: Array = []
		var total := 0.0
		for k in keys:
			total += spec_size(k, pt_args if k == "prep_table" else []).x + 0.02
		var x := -total * 0.5
		for k in keys:
			var w := spec_size(k, pt_args if k == "prep_table" else []).x
			ms.append(_m(k, x + w * 0.5, 0, 0, {"a": pt_args} if k == "prep_table" else {}))
			x += w + 0.02
		for s in longs:
			line_nodes = p.put_group(ms, s, "center")
			if line_nodes.is_empty():
				line_nodes = p.put_group(ms, s, "any")
			if line_nodes.size() > 0:
				line_side = s
				break
		if line_nodes.size() > 0:
			break
	for n in line_nodes:
		var k: String = n.get_meta("piece")
		if k == "range":
			_wall_mount(p, n, "canopy_hood")
		elif k == "prep_table":
			p.put_on(n, "pot", Vector2(-0.3, 0.0))
			p.item_on(n, "consumable", Vector2(0.25, 0.1))
	# wash-up: double steel sink with a prep table beside it on the next wall
	var others: Array = longs.filter(func(s): return s != line_side)
	var sg := p.put_group_any([_m("steel_sink", 0, 0), _m("prep_table", spec_size("steel_sink").x * 0.5 + 0.62, 0, 0, {"a": pt_args})], others, "any")
	if sg.is_empty():
		p.put_any("steel_sink", others, "any")
	# shelving with pots and pans
	for k in 2:
		var sh := p.put_any("steel_shelf", others, "any", {}, k)
		if sh == null:
			break
		_stock_levels(p, sh, [["pot", []], ["pan", []], ["pot", []], null])
	# central island prep table when there is room for walkways round it
	if minf(p.room.size.x, p.room.size.z) >= 4.4:
		var iy := p.side_yaw(line_side) if line_side != "" else 0.0
		var isl := p.put_try([_m("prep_table", 0, 0, 0, {"a": [1.8, 0.8], "c": 0.0})], _free_centres(p, 0.25), iy)
		if isl.size() > 0:
			p.put_on(isl[0], "pot", Vector2(0.3, 0))
			p.item_on(isl[0], "consumable")
	p.put_any("trash", walls, "end")


static func _laundry(p: Plan) -> void:
	p.table = "wild"
	var walls := p.quiet_walls()
	walls.sort_custom(func(a, b): return p.doors_on(a) < p.doors_on(b) or (p.doors_on(a) == p.doors_on(b) and p.wall_len(a) > p.wall_len(b)))
	var used := ""
	# washing machines in a row on the longest quiet wall, dryers on the next one
	for pair in [["washer", 0], ["dryer", 1]]:
		var key: String = pair[0]
		var ws := spec_size(key)
		for s in walls:
			if s == used:
				continue
			var n := clampi(int((p.wall_len(s) - 0.4) / (ws.x + 0.04)), 1, 8)
			var g: Array = []
			while n >= 1 and g.is_empty():
				var ms: Array = []
				for i in n:
					ms.append(_m(key, (i - (n - 1) * 0.5) * (ws.x + 0.04), 0))
				g = p.put_group(ms, s, "center")
				if g.is_empty():
					g = p.put_group(ms, s, "any")
				if g.is_empty():
					n -= 1
			if g.size() > 0:
				used = s
				break
	# folding table in the middle, a basket on it
	var ft := p.put_try([_m("folding_table", 0, 0, 0, {"a": [1.8, 0.75], "c": 0.0})], _free_centres(p, 0.25), p.side_yaw(walls[0]))
	if ft.is_empty():
		ft = p.put_group_any([_m("folding_table", 0, 0, 0, {"a": [1.5, 0.7]})], walls, "any")
	if ft.size() > 0:
		p.put_on(ft[0], "laundry_basket", Vector2(0.3, 0))
	# linen shelving and carts
	for k in 2:
		var sh := p.put_any("steel_shelf", walls, "any", {}, k + 1)
		if sh == null:
			break
		_stock_levels(p, sh, [["laundry_basket", []], ["linen_stack", []], ["linen_stack", []], ["linen_stack", []]])
	for k in 2:
		p.put_any("laundry_cart", walls, "any", {}, k)
	p.put_any("trash", walls, "end")
	p.floor_items(1)


static func _staff_room(p: Plan) -> void:
	p.table = "gas_station"
	var walls := p.quiet_walls()
	# kitchenette: fridge, counter with a kettle and coffee machine, sink
	var runs := [["fridge", "counter_drawer", "sink", "counter"], ["fridge", "counter", "sink"], ["fridge", "counter"]]
	for run in runs:
		var ms: Array = []
		var total := 0.0
		for k in run:
			total += spec_size(k).x
		var x := -total * 0.5
		for k in run:
			var w := spec_size(k).x
			ms.append(_m(k, x + w * 0.5, 0))
			x += w
		var g := p.put_group_any(ms, walls, "start")
		if g.size() > 0:
			for n in g:
				var k: String = n.get_meta("piece")
				if k.begins_with("counter"):
					p.put_on(n, "kettle" if k == "counter" else "coffee_machine", Vector2(0.15, -0.2))
					p.item_on(n, "consumable", Vector2(-0.25, 0.15))
				if k.begins_with("counter") or k == "sink":
					_wall_mount(p, n, "wall_cabinet")
			break
	# staff lockers
	if p.put_any("lockers", walls, "any", {"a": [4]}, 1) == null:
		p.put_any("lockers", walls, "any", {"a": [3]}, 1)
	# small table with chairs, a sofa against a wall
	_dining(p, "diner_table", "chair", 4)
	if p.put_any("sofa", walls, "center", {}, 2) == null and p.put_any("sofa", walls, "any", {}, 2) == null:
		p.put_any("armchair", walls, "any", {}, 2)
	_wall_board(p, walls)
	p.put_any("trash", walls, "end")
	p.put_any("plant", walls, "end", {}, 3)



# ======================================================================================================== run 4 kinds

## Book shop with gifts: bookcases full of books on every free wall, book tables (new releases) and a gift display in
## the middle, the counter with the till by the entrance, a reading chair.
static func _bookstore(p: Plan) -> void:
	p.table = "wild"
	var front := p.rel("front")
	var back := p.rel("back")
	var left := p.rel("left")
	var right := p.rel("right")
	for s in [front, left, right]:
		if p.put("checkout", s, "any", {"off": 0.9}) != null:
			break
	for s in [back, left, right]:
		for k in 8:
			if p.put(_pick(p, ["bookcase_wide", "bookcase", "bookcase_wide"]), s, "any") == null:
				break
	var cands := _free_centres(p, 0.4)
	var yaw := p.side_yaw(back)
	var n_tables := 0
	for k in 3:
		var g := p.put_try([_m("book_table", 0, 0, 0, {"a": [1.6, 0.9]})], cands, yaw)
		if g.is_empty():
			break
		n_tables += 1
		p.item_on(g[0], "")
	for k in 2:
		if p.put_try([_m("gift_table", 0, 0, 0, {"a": [1.4, 0.8]})], cands, yaw + PI * 0.5).is_empty():
			break
	p.put_any("armchair", [left, right, front], "any")
	p.put_any("plant", [front, left, right], "end")
	p.put("trash", front, "any")
	p.floor_items(1)


## Bank hall: teller counter (glass security screen, windows) across the back with staff chairs behind it, queue
## barriers in front, loan officers' desks with a visitor chair along the side walls, waiting chairs, notice board.
static func _bank_hall(p: Plan) -> void:
	p.table = "wild"
	var front := p.rel("front")
	var back := p.rel("back")
	var left := p.rel("left")
	var right := p.rel("right")
	var L := p.wall_len(back)
	var staff := 1.3           # space behind the counter for the tellers
	var tc: Array = []
	var cl := snappedf(minf(L - 2.6, 8.0), 1.6)
	while cl >= 3.2 and tc.is_empty():
		var n := int(cl / 1.6)
		var ms: Array = [_m("teller_counter", 0, staff, 0, {"a": [cl]})]
		for k in n:
			ms.append(_m("office_chair", -cl * 0.5 + (k + 0.5) * cl / n, staff - 0.7, 0.0))
		for mode in ["center", "any"]:
			tc = p.put_group(ms, back, mode)
			if tc.size() > 0:
				break
		cl -= 1.6
	if tc.size() > 0:
		var ctr: Node3D = tc[0]
		var cy := ctr.rotation.y
		var fwd := Vector2(sin(cy), cos(cy))
		var along := Vector2(cos(cy), -sin(cy))
		var c0 := Vector2(ctr.position.x, ctr.position.z)
		var csz: Vector3 = ctr.get_meta("size")
		p.put_on(ctr, "computer", Vector2(-0.3, -0.3), PI)
		p.item_on(ctr, "")
		# queue: two belt barriers parallel to the counter make a lane to the windows
		for k in 2:
			var qo := c0 + fwd * (csz.z * 0.5 + 1.6 + k * 1.1) + along * (0.4 if k == 0 else -0.4)
			p.put_at([_m("queue_line", 0, 0, 0, {"a": [minf(3.0, csz.x - 1.0)]})], qo, cy, {"no_walk": false})
	# loan officers: desk facing into the room, officer behind it, a visitor chair in front
	var ds := spec_size("desk")
	var desks := 0
	for s in [left, right, front]:
		if desks >= 2:
			break
		# officer between the wall and the desk facing the room, visitor chair on the customer side facing the officer
		var g := p.put_group([_m("desk", 0, 0.75, PI, {"c": 0.0}), _m("office_chair", 0, 0.15, 0.0, {"tuck": 0}),
			_m("chair_modern", 0, 0.75 + ds.z + 0.1, PI)], s, "any")
		if g.size() > 0:
			desks += 1
			p.put_on(g[0], "computer", Vector2(0.1, -0.3))
			p.item_on(g[0], "")
	# waiting chairs and the usual furniture
	for s in [front, left, right]:
		var cw := spec_size("chair_modern").x + 0.08
		var ms2: Array = []
		for i in 3:
			ms2.append(_m("chair_modern", (i - 1) * cw, 0))
		if p.put_group(ms2, s, "any").size() > 0:
			break
	_wall_board(p, [left, right, front])
	p.put_any("plant", [front, left, right], "end")
	p.put_any("plant", [front, left, right], "start")
	p.put("trash", front, "any")


## Bank vault: the heavy round vault door standing open inside the doorway wall, safe-deposit box walls, a counting
## table with cash boxes.
static func _bank_vault(p: Plan) -> void:
	p.table = "wild"
	var front := p.rel("front")
	var walls := p.quiet_walls([front])
	var vd := p.put("vault_door", front, "start")
	if vd == null:
		vd = p.put("vault_door", front, "end")
	for s in walls:
		for k in 4:
			if p.put("deposit_boxes", s, "any", {"a": [1.5]}) == null:
				break
	var g := p.put_try([_m("table", 0, 0)], _free_centres(p, 0.3), 0.0)
	if g.size() > 0:
		p.put_on(g[0], "crate_small", Vector2(-0.2, 0))
		p.item_on(g[0], "")
	if p.put_any("deposit_boxes", [front], "any", {"a": [1.2]}) == null:
		pass


## Liquor store: drinks coolers along the back wall, bottle shelving on the side walls, double-sided bottle racks in
## the middle, the counter with the till by the entrance.
static func _liquor_store(p: Plan) -> void:
	p.table = "gas_station"
	var front := p.rel("front")
	var back := p.rel("back")
	var left := p.rel("left")
	var right := p.rel("right")
	var n_cool := 0
	for k in 4:
		if p.put("cooler", back, "start") != null:
			n_cool += 1
	for s in [front, left, right]:
		var c := p.put("checkout", s, "any", {"off": 0.9})
		if c != null:
			var bs := p.put("bottle_shelf", s, "any", {"a": [1.2]})
			break
	for s in [left, right]:
		for k in 6:
			if p.put("bottle_shelf", s, "any", {"a": [1.2]}) == null:
				break
	# racks in the middle, running from the back towards the front with 1.3 m aisles
	var gs := spec_size("bottle_gondola", [2.4])
	var along := Plan.rot2(Vector2(1, 0), p.side_yaw(back))
	var inward := Plan.rot2(Vector2(0, 1), p.side_yaw(back))
	var bw := p.wall_len(back)
	var depth := p.wall_len(left)
	var back_band := 1.95 if n_cool > 0 else 0.8
	var row_len := depth - back_band - 2.6
	var n_rows := clampi(int((bw - 2.0 * 1.4 + 1.3) / (gs.z + 1.3)), 0, 3)
	var x := (bw - (n_rows * gs.z + (n_rows - 1) * 1.3)) * 0.5 + gs.z * 0.5
	x += _rows_shift(p, back, x, n_rows, gs.z, 1.3, minf(1.4, x - gs.z * 0.5))
	for ri in n_rows:
		var units := clampi(int(row_len / gs.x), 0, 3)
		if _row_blocks_door(p, back, x, gs.z * 0.5):
			units = 0
		var ms: Array = []
		for u in units:
			ms.append(_m("bottle_gondola", 0, (u - (units - 1) * 0.5) * gs.x, PI * 0.5, {"a": [2.4]}))
		var ctr := p.wall_point(back, 0.0) + along * x + inward * (back_band + row_len * 0.5)
		var g := p.put_at(ms, ctr, p.side_yaw(back))
		while g.is_empty() and ms.size() > 1:
			ms.pop_back()
			g = p.put_at(ms, ctr, p.side_yaw(back))
		if g.size() > 0:
			p.item_on(g[0], "consumable")
		x += gs.z + 1.3
	p.put("trash", front, "any")
	p.floor_items(1, "consumable")


## Shop storeroom: steel shelving stocked with boxes along the walls, stacked cartons, a hand truck. No cash register.
static func _storeroom(p: Plan) -> void:
	p.table = "wild"
	var walls := p.quiet_walls()
	var n_sh := 0
	for s in walls:
		for k in 5:
			var sh := p.put("steel_shelf", s, "any")
			if sh == null:
				break
			n_sh += 1
			_stock_shelf(p, sh, ["box_s", "box_open_s", "box_s"])
			if n_sh == 1:
				p.item_on(sh, "")
	var cartons := false
	for s in walls:
		var cb := spec_size("carton_big")
		var g := p.put_group([_m("carton_big", -cb.x * 0.5 - 0.02, 0), _m("box", cb.x * 0.5 + 0.2, 0)], s, "end")
		if g.size() > 0:
			p.put_on(g[0], "box", Vector2.ZERO, 0.3)
			cartons = true
			break
	if not cartons:
		var c1 := p.put_any("carton_big", walls, "any")
		if c1 != null:
			p.put_on(c1, "box_s", Vector2.ZERO, 0.3)
	p.put_any("hand_truck", walls, "any")
	p.put_any("trash", walls, "start")
	p.floor_items(1)


## Snack kiosk: counter with the till under the serving window (the shopfront wall opposite the door), a drinks cooler,
## a snack shelf, boxes of stock.
static func _kiosk(p: Plan) -> void:
	p.table = "gas_station"
	var front := p.rel("front")       # the staff door
	var window := p.rel("back")       # serving window
	p.put("checkout", window, "center")
	p.put_any("cooler", [p.rel("left"), p.rel("right")], "any")
	for s in [p.rel("left"), p.rel("right"), front]:
		var sh := p.put("wall_shelf", s, "any")
		if sh != null:
			p.item_on(sh, "consumable")
			break
	var g := p.put_group_any([_m("box", 0, 0)], [p.rel("left"), p.rel("right"), front], "end")
	if g.size() > 0:
		p.put_on(g[0], "box_s", Vector2.ZERO, 0.4)
	p.put("trash", front, "any")


## Farm machine shed: tractor parked in a bay, plough and disc harrow, workbench with a pegboard, long-handled tool
## racks, steel shelving, tool chest, fuel drums and spare tractor tyres. No stalls, no hay.
static func _machine_shed(p: Plan) -> void:
	p.table = "barn"
	_vehicle(p, "tractor")
	var walls := p.quiet_walls()
	var back := p.rel("back")
	for key in ["plough", "harrow"]:
		var placed := false
		for s in [back] + walls:
			if p.put(key, s, "any", {"a": [2.4] if key == "harrow" else []}) != null:
				placed = true
				break
		if not placed:
			p.put_try([_m(key, 0, 0)], _free_centres(p, 0.5), p.side_yaw(back))
	for s in walls:
		var wb := p.put("workbench", s, "any")
		if wb != null:
			_pegboard_over(p, wb)
			p.item_on(wb, "material")
			break
	for s in walls:
		if p.put("farm_tool_rack", s, "any", {"a": [1.6]}) != null:
			break
	for s in walls:
		var sh := p.put("steel_shelf", s, "any")
		if sh != null:
			_stock_shelf(p, sh, ["box_s", "box_open_s"])
			break
	p.put_any("tool_chest", walls, "any")
	var drums := false
	for s in walls:
		if p.put_group([_m("fuel_drum", 0, 0), _m("fuel_drum_b", 0.75, 0), _m("fuel_drum", 0.37, 0.62)], s, "end").size() > 0:
			drums = true
			break
	if not drums:
		for k in 2:
			p.put_any("fuel_drum" if k == 0 else "fuel_drum_b", walls, "any")
	for s in walls:
		var ts := spec_size("tire_big")
		if p.put_group([_m("tire_big", 0, 0), _m("tire_big", ts.x + 0.05, 0)], s, "start").size() > 0:
			break
	p.floor_items(1, "material")


## Small bathroom (trailer / cabin): toilet, basin with a mirror, shower cubicle. No bathtub, no washing machine.
static func _small_bathroom(p: Plan) -> void:
	p.table = "hospital"
	var walls := p.quiet_walls()
	var wc: Node3D = null
	for all in [false, false, true]:
		if wc != null:
			break
		var removed: Array = [] if not all else p.relax_corridors(false)
		for s in walls:
			wc = p.put("toilet", s, "any")
			if wc != null:
				break
		if all:
			p.restore_corridors(removed)
	var sh: Node3D = null
	for s in walls:
		for mode in ["start", "end", "any"]:
			sh = p.put("shower", s, mode)
			if sh != null:
				break
		if sh != null:
			break
	if sh == null:
		# pass-through bathroom (doors on two walls): the second door's corridor may give way for the shower
		var removed1 := p.relax_corridors(false)
		for s in walls:
			sh = p.put("shower", s, "any")
			if sh != null:
				break
		p.restore_corridors(removed1)
	var v: Node3D = null
	for s in walls:
		v = p.put("vanity", s, "any")
		if v != null:
			_wall_mount(p, v, "mirror")
			break
	if v == null:
		var removed2 := p.relax_corridors(false)
		for s in walls:
			v = p.put("vanity_plain", s, "any")
			if v != null:
				_wall_mount(p, v, "mirror")
				break
		p.restore_corridors(removed2)
	if v != null:
		p.item_on(v, "medical", Vector2(0.3, 0.1))



## True when a shelf row running from wall `back` towards the opposite wall, centred `x` m along `back` with half width
## `half_w`, stands in line with a door on the opposite wall (you would walk in and face the end of the row).
static func _row_blocks_door(p: Plan, back: String, x: float, half_w: float) -> bool:
	var opp := p.opposite(back)
	for d in p.doors:
		if d["side"] != opp:
			continue
		var dt := p.wall_len(back) - p.wall_t(opp, d["wall"])
		if absf(x - dt) < half_w + 0.75:
			return true
	return false



## Sideways shift (m along `back`) for a block of n shelf rows (first centre x0, row width rw, aisle) that lines an
## aisle up with every door on the opposite wall, keeping the rows `margin` m off the side walls. 0 when no shift
## clears the doors (the blocking rows are then left out by _row_blocks_door).
static func _rows_shift(p: Plan, back: String, x0: float, n: int, rw: float, aisle: float, margin: float) -> float:
	if n < 1:
		return 0.0
	var bw := p.wall_len(back)
	var best := 0.0
	var best_ok := false
	var k := 0
	while k <= 40:
		for sgn in [1.0, -1.0]:
			var sh: float = float(sgn) * k * 0.1
			var first: float = x0 + sh - rw * 0.5
			var last: float = x0 + sh + (n - 1) * (rw + aisle) + rw * 0.5
			if first < margin - 0.001 or last > bw - margin + 0.001:
				continue
			var ok := true
			for i in n:
				if _row_blocks_door(p, back, x0 + sh + i * (rw + aisle), rw * 0.5):
					ok = false
					break
			if ok:
				return sh
			if k == 0:
				break
		k += 1
	return best if best_ok else 0.0
