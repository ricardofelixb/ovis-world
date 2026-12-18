extends "res://characters/cast/sculpt.gd"

# Same millimetres, fillets and finishes as the lead cast. All desks share
# one set of indexed meshes, including the little ram instead of a second rig.
const JADE := "15414a"
const BRASS := "d39c55"
const WOOL := "fff6e9"
const COCOA := "59403c"
static var kit: Dictionary[String, Mesh] = {}


func accessories() -> Dictionary[String, Mesh]:
	if not kit.is_empty():
		return kit
	if not paint.shader:
		paint.shader = preload("res://characters/cast/finish.gdshader")
	# Pocket notebook with a leather blotter, spun hinge and inset keys.
	_p("503528", 0,-14,150, 328,8,370, 8,FELT)
	_p(JADE, 0,-5,150, 324,5,366, 5,FELT)
	_p("0e3037", 0,-2,43, 198,4,182, 0,FELT)
	for side: int in [-1,1]:
		for stitch in range(-8,9):
			_p("a9af94", side*298,0,150+stitch*39, 2,1,11, 1,FELT)
	_p("283441", 0,14,355, 227,14,104, 12,METAL)
	_p("93b2b3", 0,29,355, 225,6,103, 6,METAL)
	for row in 3:
		for col in range(-5,6):
			_p(INK, col*36,40,306+row*34, 16,6,14, 5)
	_p(BRASS, 0,37,451, 194,10,10, 9,METAL)
	_p(BRASS, 0,150,474, 227,119,12, 12,METAL,0,11)
	_p(JADE, 0,151,482, 222,115,9, 9,VINYL,0,11)
	_p(INK, 0,151,466, 217,111,6, 6,GLASS,0,11)
	for row in 5:
		var width := 48 + (row * 53) % 92
		_p("91dfc2" if row % 2 else "ffdea8", width-184,219-row*22,466-row*4, width,4,2, 2,LIGHT)
	for i in 8:
		var radial := Vector2.UP.rotated(i*PI/4) * 47
		_p(BRASS, radial.x,150+radial.y,493+radial.y*.194, 4,10,4, 4,METAL,i*45,11)
	_join("Laptop")
	_p(CREAM, 0,150,492, 28,28,6, 0,LIGHT)
	_join("Signal")
	_p(GOLD, 0,-9,520, 299,8,3, 3,LIGHT)
	for s: int in [-1,1]:
		_p(GOLD, 0,151+s*108,485+s*21, 210,4,7, 4,LIGHT,0,11)
		_p(GOLD, s*210,151,485, 4,110,7, 4,LIGHT,0,11)
	_join("Selection")
	# Countertop page marker, lettering centred on the enamel face.
	_p(INK, 0,-74,-22, 59,7,33, 7)
	_p(BRASS, 0,-68,-22, 55,3,29, 3,METAL)
	_p(BRASS, 0,-48,-22, 7,19,7, 6,METAL)
	_p(BRASS, 0,0,-13, 62,39,11, 11,METAL)
	_p(JADE, 0,0,-6, 57,34,5, 5)
	_join("Badge")
	kit = parts
	return kit


func sheep() -> Dictionary[String, Mesh]:
	if library.has(&"sheep"):
		return library[&"sheep"]
	species = &"sheep"
	eye = "301f20"
	_p(WOOL, 0,166,0, 176,166,144, 0,FELT)
	_p("c96a44", 0,263,0, 168,32,128, 0,FELT)
	_p(BRASS, 0,222,139, 30,33,10, 10,METAL)
	for s: int in [-1,1]:
		_p(COCOA, s*96,51,143, 68,51,84, 0,FELT)
	_join("Body")
	_p(WOOL, 0,10,-9, 224,215,184, 0,FELT)
	_p(COCOA, 0,-23,64, 187,159,126, 0,FELT)
	_p("321e20", 0,-48,188, 23,14,11, 0,GLASS)
	_p(COCOA, 0,-77,172, 66,29,15, 0,FELT)
	for s: int in [-1,1]:
		_p(COCOA, s*232,20,0, 93,46,45, 0,FELT,-s*22)
		_p("efaa94", s*244,17,28, 61,31,21, 0,FELT,-s*22)
		_p("c37c70", s*120,-49,158, 24,11,6, 0,FELT,0,0,s*28)
		_p(WOOL, s*188,-58,53, 49,61,66, 0,FELT)
	for i in range(-3,4):
		_p(WOOL, i*54,135-i*i*6,118-i*i*9, 62,57,64, 0,FELT)
		_p(WOOL, i*49,189-i*i*9,36, 68,63,84, 0,FELT)
	_join("Head")
	_face()
	_p(WOOL, 0,0,0, 52,52,75, 0,FELT)
	_join("Sleeve")
	for s: int in [-1,1]:
		_p(WOOL, 0,4,-32, 58,49,44, 0,FELT)
		for toe: int in [-1,1]:
			_p(COCOA, toe*23,0,9, 28,45,47, 0,FELT)
		_join("Hand" + str(s))
	library[species] = parts
	return parts
