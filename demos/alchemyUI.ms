// Alchemy UI system.
//
// A layout consists of a hierarchy of Rects or Rect subclasses.
// Some of those know how to render themselves and respond to
// input events.

import "mapUtil"
import "grfon"
import "Rect"
import "layout"
import "importUtil"
ensureImport ["keyMap", "mathUtil"]
rl = raylib
// (MSAA is antialiasing, which smooths the edges of shapes.)
rl.SetConfigFlags rl.FLAG_WINDOW_HIGHDPI + rl.FLAG_WINDOW_RESIZABLE + rl.FLAG_MSAA_4X_HINT
rl.InitWindow

// Image resize methods (applied separately for horizontal and vertical)
STRETCH = "STRETCH"  // scale image directly into output size
SLICE = "SLICE"  // keep ends constant size, but scale middle in between
TILE = "TILE"  // repeat image as needed to fill space

//----------------------------------------------------------------------
// Global helper function

// Normalize a value that may be a single number, a pair, or a quad
// into a list of the expected length (2 or 4).
normalizeSides = function(val, count)
	if val isa number then
		result = []
		for i in range(1, count)
			result.push val
		end for
		return result
	end if
	if val.len == 2 and count == 4 then
		return [val[0], val[1], val[0], val[1]]
	end if
	return val
end function

// file.readAll really should be part of the built-in API, but:
file_readAll = function(path)
	f = file.open(path)
	if not f then
		print "Unable to open file: " + path
		exit
	end if
	result = f.read
	f.close
	return result
end function

qa = {}
qa.assert = function(condition, msg)
	if condition then return
	if msg then
		msg = "Assertion failed: " + msg
	else
		msg = "Assertion failed"
	end if
	print msg
	for loc in stackTrace
		print " - " + loc
	end for
	exit
end function

//----------------------------------------------------------------------
// Font: represents a TrueType font; internally, it caches a Raylib
// font for each size it has needed.  It also provides handy drawing
// methods for common needs (drawing centered text, etc.).
Font = {}
Font.path = ""    // source path to font file
Font.cache = null // map of pixel size : Raylib font
Font.defaultSize = 24	// default size when not otherwise specified

Font.Load = function(path, defaultSize)
	info = file.info(path)
	if not info then
		print "Font path not found: " + path
		exit
	end if
	font = new self
	font.path = path
	font.cache = {}
	if defaultSize != null then font.defaultSize = defaultSize
	print "Made font: " + font
	return font
end function

Font.get = function(logicalSize)
	if not (logicalSize isa number) then
		print "Invalid argument to Font.get: " + logicalSize
		print stackTrace
		exit
	end if
	pixelSize = logicalSize * rl.GetWindowScaleDPI.x
	if not self.cache.hasIndex(pixelSize) then
		print "Loading font cache for " + pixelSize
		self.cache[pixelSize] = rl.LoadFontEx(self.path, pixelSize, null, 0)
	end if
	return self.cache[pixelSize]
end function

Font.print = function(s="", x=0, y=0, size=null, color=null)
	if color == null then color = [200, 200, 200, 255]
	if size == null then size = self.defaultSize
	rl.DrawTextEx self.get(size), s, [x, y], size, 0, color
end function

Font.width = function(s="M", fontSize)
	if fontSize == null then fontSize = self.defaultSize
	size = rl.MeasureTextEx(self.get(fontSize), s, fontSize, 0)
	return size.x
end function

Font.printCentered = function(s="", x=0, y=0, fontSize=null, color=null)
	w = self.width(s, fontSize)
	self.print s, x - w/2, y, fontSize, color
end function

// Get as much of the start of a string as fits in the given width, with "..."
// at the end if we had to leave anything out.
Font.shorten = function(s, maxWidth, fontSize=null)
	if self.width(s, fontSize) <= maxWidth then return s
	low = 0
	high = s.len - 1
	while low < high
		mid = ceil((low + high) / 2)
		if self.width(s[:mid] + "...", fontSize) <= maxWidth then low = mid else high = mid - 1
	end while
	return s[:low] + "..."
end function

// Break a string into lines that fit in the given width, as a list.  (But a
// single word that's too long is left as it is.)
Font.wrap = function(s, maxWidth, fontSize=null)
	result = []
	line = ""
	for word in s.split(" ")
		if line and self.width(line + " " + word, fontSize) > maxWidth then
			result.push line
			line = word
		else if line then
			line += " " + word
		else
			line = word
		end if
	end for
	result.push line
	return result
end function

//----------------------------------------------------------------------

// SourceFrame: a class that represents a portion of an image,
// and info about how this should be rendered into a framebuffer.
// All coordinates here are in SOURCE PIXELS, not logical (dest)
// units.  outset may be a single number applied to all four sides,
// or [hor, ver] values applied to horizontal and vertical sides, or
// .x, top, right, bottom] values supplied separately. Similarly,
// the hSides and vSides may be given as a single value, or a pair
// of values .x, right] or [top, bottom].
SourceFrame = {}
SourceFrame.image = null  // Raylib image
SourceFrame.srcR = null  // Rect describing source area in image
SourceFrame.outset = null // .x, top, right, bottom] in atlas pixels
SourceFrame.hType = STRETCH  // how to fill space horizontally
SourceFrame.vType = STRETCH  // how to fill space vertically
SourceFrame.hSides = null // .x, right] in atlas pixels
SourceFrame.vSides = null // [top, bottom] in atlas pixels
SourceFrame.imageScale = 1  // ratio of atlas pixels to logical points

SourceFrame.MakeFromResData = function(resMap, image, imageScale=1)
	noob = new self
	noob.image = image
	noob.imageScale = imageScale
	r = resMap.sourcePos
	noob.srcR = Rect.MakeXYWH(r[0], r[1], r[2], r[3])
	noob.hType = resMap.get("hType", noob.hType).upper
	noob.vType = resMap.get("vType", noob.vType).upper
	os = resMap.get("outset", 0)
	noob.outset = normalizeSides(os, 4)
	hs = resMap.get("hSides", 0)
	noob.hSides = normalizeSides(hs, 2)
	vs = resMap.get("vSides", 0)
	noob.vSides = normalizeSides(vs, 2)
	return noob
end function

SourceFrame.render = function(destR)
	// Draw our source frame to the given destination rect
	// (given in logical units, i.e. points).
	srcX = self.srcR.x; srcY = self.srcR.y
	srcW = self.srcR.width; srcH = self.srcR.height
	scale = self.imageScale

	// Start with the dest rect in logical points
	destX = destR.x; destY = destR.y
	destW = destR.width; destH = destR.height

	// Expand dest to account for outset (atlas pixels → logical points)
	os = self.outset
	if os then
		destX -= os[0] / scale
		destY -= os[1] / scale
		destW += (os[0] + os[2]) / scale
		destH += (os[1] + os[3]) / scale
	end if

	// Build horizontal strips: each is [srcX, srcW, destX, destW]
	if self.hType == STRETCH then
		hStrips = [[srcX, srcW, destX, destW]]
	else if self.hType == TILE then
		tileW = srcW / scale
		hStrips = []
		x = destX
		while x < destX + destW
			w = tileW
			sw = srcW
			if x + w > destX + destW then
				w = destX + destW - x
				sw = w * scale
			end if
			hStrips.push [srcX, sw, x, w]
			x += tileW
		end while
	else if self.hType == SLICE then
		leftSrcW = self.hSides[0]; rightSrcW = self.hSides[1]
		leftW = leftSrcW / scale; rightW = rightSrcW / scale
		midSrcW = srcW - leftSrcW - rightSrcW
		midDestW = destW - leftW - rightW
		if midDestW < 0 then midDestW = 0
		hStrips = []
		hStrips.push [srcX, leftSrcW, destX, leftW]
		if midDestW > 0 then
			hStrips.push [srcX + leftSrcW, midSrcW, destX + leftW, midDestW]
		end if
		hStrips.push [srcX + srcW - rightSrcW, rightSrcW, destX + destW - rightW, rightW]
	end if

	// Build vertical strips: each is [srcY, srcH, destY, destH]
	if self.vType == STRETCH then
		vStrips = [[srcY, srcH, destY, destH]]
	else if self.vType == TILE then
		tileH = srcH / scale
		vStrips = []
		y = destY
		while y < destY + destH
			h = tileH
			sh = srcH
			if y + h > destY + destH then
				h = destY + destH - y
				sh = h * scale
			end if
			vStrips.push [srcY, sh, y, h]
			y += tileH
		end while
	else if self.vType == SLICE then
		topSrcH = self.vSides[0]; bottomSrcH = self.vSides[1]
		topH = topSrcH / scale; bottomH = bottomSrcH / scale
		midSrcH = srcH - topSrcH - bottomSrcH
		midDestH = destH - topH - bottomH
		if midDestH < 0 then midDestH = 0
		vStrips = []
		vStrips.push [srcY, topSrcH, destY, topH]
		if midDestH > 0 then
			vStrips.push [srcY + topSrcH, midSrcH, destY + topH, midDestH]
		end if
		vStrips.push [srcY + srcH - bottomSrcH, bottomSrcH, destY + destH - bottomH, bottomH]
	end if

	// Draw each combination of horizontal and vertical strips
	for hs in hStrips
		for vs in vStrips
			srcRect = [hs[0], vs[0], hs[1], vs[1]]
			destRect = [hs[2], vs[2], hs[3], vs[3]]
			rl.DrawTexturePro self.image, srcRect, destRect, [0,0], 0, rl.WHITE
		end for
	end for
end function

//----------------------------------------------------------------------
// RenderContext: all the information a control needs to render itself;
// also includes a pipeline for handling events.
RenderContext = {}
// base (or "root") Rect that all control coordinates are relative to:
RenderContext.root = Rect.MakeXYWH(0, 0, 960, 640)
// all the SourceFrames in the resources file; map by name:
RenderContext.sourceFrames = null
// all the Fonts in the rources file; map by name:
RenderContext.fonts = null
// folder that the theme was loaded from, which also has layouts for standard dialogs:
RenderContext.dirPath = ""

RenderContext.MakeFromResData = function(data, dirPath)
	// Given a map of raw data, such as a parsed .grfon file,
	// build a new RenderContext with all resources loaded.
	rc = new RenderContext
	rc.title = data.title
	rc.dirPath = dirPath
	rc.atlasTex = rl.LoadTexture(file.child(dirPath, data.atlas))	
	qa.assert rc.atlasTex
	atlasScale = data.get("atlasScale", 1)

	rc.sourceFrames = {}
	for kv in data.images
		rc.sourceFrames[kv.key] = SourceFrame.MakeFromResData(
		  kv.value, rc.atlasTex, atlasScale)
	end for

	rc.fonts = {}
	for kv in data.fonts
		fileName = kv.value.name + ".ttf"
		fontPath = file.child(dirPath, fileName)
		if not file.exists(fontPath) then
			fontPath = file.child(file.parent(dirPath), fileName)
			qa.assert file.exists(fontPath)
		end if
		rc.fonts[kv.key] = Font.Load(fontPath, kv.value.size)
	end for

	rc.colors = data.colors

	return rc
end function

// Get an actual color, given either the name of a theme color (like
// "weakText") or a literal color (like "#CCCCCC").  If color is null,
// then use the default instead.
RenderContext.findColor = function(color, default)
	if color == null then color = default
	if self.colors.hasIndex(color) then return self.colors[color]
	return color
end function

// The control that keyboard input goes to, if any.  The app should call
// focus.handleKeys(context) on each frame, and call setFocus (perhaps with
// null) whenever the mouse is pressed.
RenderContext.focus = null

RenderContext.setFocus = function(control)
	old = self.focus
	if refEquals(old, control) then return
	self.focus = control
	if old != null then
		old.hasFocus = false
		old.loseFocus
	end if
	if control != null then
		control.hasFocus = true
		control.gainFocus
	end if
end function

// Respond to a press of the mouse button, by passing it to whichever of the given
// controls wants it most (if any).  This also updates the focus.
RenderContext.pressMouse = function(controls, mouse)
	bestCtl = null
	bestScore = 0
	for ctl in controls
		score = ctl.canCaptureMouse(self, mouse)
		if score > bestScore then
			bestScore = score
			bestCtl = ctl
		end if
	end for
	// Any press takes the focus away from an edit field (unless it's in that
	// field).  Do this first, so that it can finish up before anything else.
	if bestCtl != null and bestCtl.canFocus then
		self.setFocus bestCtl
	else
		self.setFocus null
	end if
	if bestCtl != null then bestCtl.captureMouse
end function

// The Dialog now open, if any.  While there is one, the app should give all input
// to it, and render it on top of everything else.  See Dialog.
RenderContext.dialog = null

// Find whether an open dialog keeps the given control from being used.  (Controls under
// a dialog are still rendered, so any that check for input then should call this.)
RenderContext.isBlocked = function(control)
	if self.dialog == null then return false
	for ctl in self.dialog.controls
		if refEquals(ctl, control) then return false
	end for
	return true
end function

//----------------------------------------------------------------------
// Control: a standard Rect subclass that handles rendering and
// basic input events.
Control = new Rect
Control.name = "Control"
Control.sourceFrame = null
Control.box = null  // layout Box that positions this control, if any

Control.Make = function(name, bounds)
	noob = new self
	if name then noob.name = name
	if bounds then noob.setXYWH(
	  bounds.x, bounds.y, bounds.width, bounds.height)
	return noob
end function

Control.render = function(context)
	// Subclasses must override this.
end function

Control.canCaptureMouse = function(context, xy)
	// Return 0 if you don't want to capture this click (e.g. 
	// because you can't, or it's well out of bounds); 0.5
	// if willing to capture but it doesn't seem ideal; or 1
	// if this is definitely a click for this control.
	if @self.captureMouse == null then return 0
	bounds = self.relativeTo(context.root)
	if bounds.contains(xy) then return 1
	bounds.outset 10 * rl.GetWindowScaleDPI.x
	if bounds.contains(xy) then return 0.5
	return 0
end function

Control.captureMouse = null

// Keyboard focus.  Controls that accept typing should set canFocus to true, and
// override handleKeys.  See RenderContext.setFocus, which maintains hasFocus
// and calls gainFocus and loseFocus just after it changes.
Control.canFocus = false
Control.hasFocus = false
Control.wantsEnter = false  // whether the Enter key is for this control, even in a Dialog
Control.gainFocus = function
end function
Control.loseFocus = function
end function
Control.handleKeys = function(context)
end function
// Standard edit commands: "cut", "copy", "paste", "delete", and "selectAll".
// Controls don't look for shortcuts for these; instead, the app should have menu
// items for them, which call these methods on the control with the focus.
Control.canDoCommand = function(command)
	return false
end function
Control.doCommand = function(command)
end function

Control.moveToBox = function
	// Update our bounds from our layout box.  Call this after resolving
	// the layout.  Edges are rounded to whole units, so that things stay
	// crisp, and neighbors that share an edge still meet exactly.
	b = self.box
	self.setXYMaxXMaxY round(b.left), round(b.top), round(b.right), round(b.bottom)
end function

//----------------------------------------------------------------------
// Panel: a plain rectangular area with a background color and a border,
// normally used behind other controls.
Panel = new Control
Panel.name = "Panel"
Panel.color = null        // theme color name or literal color; default "panel"
Panel.borderColor = null  // same; default "panelBorder"

Panel.render = function(context)
	destR = self.relativeTo(context.root)
	rl.DrawRectangle destR.x, destR.y, destR.width, destR.height,
	  context.findColor(self.color, "panel")
	rl.DrawRectangleLines destR.x, destR.y, destR.width, destR.height,
	  context.findColor(self.borderColor, "panelBorder")
end function

//----------------------------------------------------------------------
// PushButton: a control that the user can press to invoke some event.
// Comes in several styles (but for now, just the "main button" style,
// mostly used at the bottom of modal dialogs).
PushButton = new Control
PushButton.name = "PushButton"
PushButton.caption = "caption"
PushButton.enabled = true    // a value, or a function that returns one
PushButton.trackingMouse = false
Control.onClick = null  // function called on successful click

// Handle the mouse, if it was pressed on this button.  Returns whether we should
// be drawn as pressed.
PushButton._trackPress = function(bounds)
	if not self.trackingMouse then return false
	inBounds = bounds.contains(rl.GetMouseX, rl.GetMouseY)
	if rl.IsMouseButtonReleased then
		self.trackingMouse = false
		if inBounds then self.onClick
		return false
	end if
	return inBounds
end function

PushButton.canCaptureMouse = function(context, xy)
	if not self.enabled then return 0
	return super.canCaptureMouse(context, xy)
end function

PushButton.render = function(context)
	destR = self.relativeTo(context.root)
	captionColor = context.colors.buttonCaption
	src = context.sourceFrames.ButtonMed
	if self._trackPress(destR) then
		src = context.sourceFrames.ButtonMedFlat
		captionColor = context.colors.buttonPressedCaption
		destR.offset 0, 1
	else if not self.enabled then
		src = context.sourceFrames.ButtonMedFlat
		captionColor = context.colors.disabledText
	end if
	src.render destR
	font = context.fonts.System
	font.printCentered self.caption, destR.centerX, destR.y+6,
			font.defaultSize, captionColor
end function

PushButton.captureMouse = function
	self.trackingMouse = true
end function

//----------------------------------------------------------------------
// FlatButton: a plain rectangular button, of any size, with a small caption.  It can
// also be drawn as selected, for use in a row of buttons that are different choices.
FlatButton = new PushButton
FlatButton.name = "FlatButton"
FlatButton.font = "SmallSystem"
FlatButton.selected = false   // a value, or a function that returns one

FlatButton.render = function(context)
	r = self.relativeTo(context.root)
	colors = context.colors
	pressed = self._trackPress(r)
	backColor = colors.panelHeader
	if self.selected then backColor = colors.accent
	if pressed then backColor = colors.textSelection
	faceColor = colors.text
	if not self.enabled then faceColor = colors.disabledText
	rl.DrawRectangle r.x, r.y, r.width, r.height, backColor
	rl.DrawRectangleLines r.x, r.y, r.width, r.height, colors.fieldBorder
	self.drawFace context, r, faceColor
end function

// Draw what's on the button.  Subclasses can override this.
FlatButton.drawFace = function(context, r, color)
	font = context.fonts[self.font]
	font.printCentered self.caption, round(r.centerX), round(r.centerY - font.defaultSize / 2),
	  null, color
end function

//----------------------------------------------------------------------
// IconButton: a small, flat button that shows an icon (see drawIcon).
IconButton = new FlatButton
IconButton.name = "IconButton"
IconButton.icon = "up"

IconButton.drawFace = function(context, r, color)
	drawIcon self.icon, r.centerX, r.centerY, color
end function

// Draw a simple icon, about 14 units wide, centered at the given position:
// "folder", "document", or "up" (an arrow).
drawIcon = function(icon, centerX, centerY, color)
	x = round(centerX) - 7
	y = round(centerY) - 7
	if icon == "folder" then
		rl.DrawRectangle x, y + 2, 6, 3, color
		rl.DrawRectangle x, y + 4, 14, 8, color
	else if icon == "document" then
		rl.DrawRectangleLines x + 2, y, 10, 14, color
		for lineY in [4, 7, 10]
			rl.DrawRectangle x + 4, y + lineY, 6, 1, color
		end for
	else if icon == "up" then
		rl.DrawLineEx [x + 7, y + 2], [x + 7, y + 13], 2, color
		rl.DrawLineEx [x + 7, y + 2], [x + 2, y + 7], 2, color
		rl.DrawLineEx [x + 7, y + 2], [x + 12, y + 7], 2, color
	end if
end function

//----------------------------------------------------------------------
// ToggleSwitch: a sliding on/off switch.  It's drawn at a fixed size, at the
// left side of its bounds and centered vertically.
ToggleSwitch = new Control
ToggleSwitch.name = "ToggleSwitch"
ToggleSwitch.on = false
ToggleSwitch.onChange = null  // function called after the user flips the switch
ToggleSwitch.trackWidth = 36
ToggleSwitch.trackHeight = 20
ToggleSwitch.slideTime = 0.12  // how long the knob takes to move, in seconds
ToggleSwitch.trackingMouse = false
ToggleSwitch._slide = null    // where the knob is, from 0 (off) to 1 (on)

ToggleSwitch.render = function(context)
	bounds = self.relativeTo(context.root)
	pressed = false
	if self.trackingMouse then
		pressed = bounds.contains(rl.GetMouseX, rl.GetMouseY)
		if not rl.IsMouseButtonDown then
			self.trackingMouse = false
			if pressed then
				self.on = not self.on
				self.onChange
			end if
			pressed = false
		end if
	end if

	// Slide the knob towards where it should be.
	goal = self.on != 0
	if self._slide == null then self._slide = goal
	maxStep = rl.GetFrameTime / self.slideTime
	if abs(goal - self._slide) <= maxStep then
		self._slide = goal
	else
		self._slide += maxStep * sign(goal - self._slide)
	end if

	w = self.trackWidth
	h = self.trackHeight
	x = bounds.x
	y = round(bounds.centerY - h/2)
	trackColor = "fieldBackground"
	borderColor = "fieldBorder"
	if self.on then
		trackColor = "accent"
		borderColor = "accent"
	end if
	rl.DrawRectangleRounded [x, y, w, h], 1, 12, context.colors[borderColor]
	rl.DrawRectangleRounded [x+1, y+1, w-2, h-2], 1, 12, context.colors[trackColor]
	knobColor = "text"
	if pressed then knobColor = "weakText"
	knobX = x + h/2 + (w - h) * self._slide
	rl.DrawCircleV [knobX, y + h/2], h/2 - 3, context.colors[knobColor]
end function

ToggleSwitch.captureMouse = function
	self.trackingMouse = true
end function

//----------------------------------------------------------------------
// StaticText: a control that just displays a string of text.  It normally
// does not have any user interaction (except maybe supporting Copy if
// the user really wants to do that).
StaticText = new Control
StaticText.name = "StaticText"
StaticText.text = "Text goes here"
StaticText.font = "System"
StaticText.color = null  // theme color name or literal color; default "text"
StaticText.align = "left"  // or "center"
StaticText.wrap = false    // whether to break the text into lines that fit our width

StaticText.render = function(context)
	destR = self.relativeTo(context.root)
	color = context.findColor(self.color, "text")
	font = context.fonts[self.font]
	lines = [self.text]
	if self.wrap then lines = font.wrap(self.text, destR.width)
	y = destR.y
	for line in lines
		x = destR.x
		if self.align == "center" then x = round(destR.centerX - font.width(line) / 2)
		font.print line, x, y, font.defaultSize, color
		y += round(font.defaultSize * 1.3)
	end for
end function

//----------------------------------------------------------------------
// ScrollBar: a vertical or horizontal scroll bar.  This is assumed to be the same
// length as the view that it scrolls (that is, the same height if it's vertical, or
// the same width if horizontal).  All sizes and positions here are in the direction
// that it scrolls.
ScrollBar = new Control
ScrollBar.name = "ScrollBar"
ScrollBar.direction = "vertical"  // or "horizontal"
ScrollBar.contentSize = 0   // full size of the content
ScrollBar.scroll = 0        // how far down (or to the right) the content is scrolled
ScrollBar.trackingMouse = false
ScrollBar._newPress = false   // true when there's a mouse press yet to be handled
ScrollBar._dragOffset = null  // from the mouse to the start of the thumb, if dragging that

// Get the size of the view, which is also our own length.
ScrollBar.viewSize = function
	if self.direction == "horizontal" then return self.width
	return self.height
end function

ScrollBar.maxScroll = function
	return mathUtil.max(0, self.contentSize - self.viewSize)
end function

ScrollBar.scrollTo = function(position)
	self.scroll = round(mathUtil.clamp(position, 0, self.maxScroll))
end function

// Scroll no more than needed to show the part of the content with the given start
// (its top or left side) and size.
ScrollBar.reveal = function(start, size)
	if self.scroll > start then self.scrollTo start
	if self.scroll < start + size - self.viewSize then self.scrollTo start + size - self.viewSize
end function

ScrollBar._thumbSize = function
	return mathUtil.max(24, round(self.viewSize * self.viewSize / self.contentSize))
end function

// Get where the thumb starts, relative to the start of the scroll bar.
ScrollBar._thumbStart = function
	return round((self.viewSize - self._thumbSize) * self.scroll / self.maxScroll)
end function

ScrollBar.captureMouse = function
	self.trackingMouse = true
	self._newPress = true
end function

ScrollBar._trackMouse = function(bounds)
	if self.direction == "horizontal" then
		mousePos = rl.GetMouseX - bounds.x
	else
		mousePos = rl.GetMouseY - bounds.y
	end if
	if self._newPress then
		self._newPress = false
		self._dragOffset = null
		if mousePos < self._thumbStart then
			self.scrollTo self.scroll - self.viewSize
		else if mousePos >= self._thumbStart + self._thumbSize then
			self.scrollTo self.scroll + self.viewSize
		else
			self._dragOffset = self._thumbStart - mousePos
		end if
	else if self._dragOffset != null then
		fraction = (mousePos + self._dragOffset) / (self.viewSize - self._thumbSize)
		self.scrollTo fraction * self.maxScroll
	end if
	if not rl.IsMouseButtonDown then self.trackingMouse = false
end function

ScrollBar.render = function(context)
	bounds = self.relativeTo(context.root)
	colors = context.colors
	rl.DrawRectangle bounds.x, bounds.y, bounds.width, bounds.height, colors.panel
	rl.DrawRectangleLines bounds.x, bounds.y, bounds.width, bounds.height, colors.fieldBorder
	self.scrollTo self.scroll  // (in case our size, or that of the content, has changed)
	if self.maxScroll == 0 then
		self.trackingMouse = false
		return
	end if
	if self.trackingMouse then self._trackMouse bounds
	color = colors.fieldBorder
	if self.trackingMouse and self._dragOffset != null then color = colors.weakText
	if self.direction == "horizontal" then
		thumb = Rect.MakeXYWH(bounds.x + self._thumbStart, bounds.y, self._thumbSize, bounds.height)
	else
		thumb = Rect.MakeXYWH(bounds.x, bounds.y + self._thumbStart, bounds.width, self._thumbSize)
	end if
	thumb.inset 2
	rl.DrawRectangleRounded [thumb.x, thumb.y, thumb.width, thumb.height], 1, 8, color
end function

//----------------------------------------------------------------------
// ListBox: a list of items, one of which may be selected.  By default each item
// is a string, but subclasses can use anything, by overriding drawItem.
ListBox = new Control
ListBox.name = "ListBox"
ListBox.font = "SmallSystem"
ListBox.items = []
ListBox.selected = null    // index of the selected item, if any
ListBox.rowHeight = 22
ListBox.scrollBar = null   // the ScrollBar to use, if any
ListBox.onSelect = null    // function called when the user selects something (or nothing)
ListBox.onOpen = null      // function called when the user double-clicks an item
ListBox._newPress = false  // true when there's a mouse press yet to be handled
ListBox._pressItem = null  // what was last clicked, and when
ListBox._pressTime = -1

ListBox.drawItem = function(context, item, bounds)
	font = context.fonts[self.font]
	font.print item, bounds.x + 8, round(bounds.centerY - font.defaultSize/2), null, context.colors.text
end function

ListBox.canSelect = function(item)
	return true
end function

// Show the given items, with none selected.
ListBox.setItems = function(items)
	self.items = items
	self.selected = null
	if self.scrollBar != null then self.scrollBar.scroll = 0
end function

ListBox.selectedItem = function
	if self.selected == null then return null
	return self.items[self.selected]
end function

// Select an item by index (or null for none), and scroll to it.
ListBox.select = function(index)
	self.selected = index
	if index != null and self.scrollBar != null then
		self.scrollBar.contentSize = self.items.len * self.rowHeight
		self.scrollBar.reveal index * self.rowHeight, self.rowHeight
	end if
	self.onSelect
end function

// Select the next item up (-1) or down (1) that can be, if any.
ListBox.moveSelection = function(direction)
	i = self.selected
	if i == null then
		i = -1
		if direction < 0 then i = self.items.len
	end if
	i += direction
	while 0 <= i < self.items.len
		if self.canSelect(self.items[i]) then
			self.select i
			return
		end if
		i += direction
	end while
end function

ListBox._scrollY = function
	if self.scrollBar == null then return 0
	return self.scrollBar.scroll
end function

ListBox.captureMouse = function
	self._newPress = true  // (we need the context to do the rest)
end function

ListBox._handlePress = function(bounds)
	self._newPress = false
	index = floor((rl.GetMouseY - bounds.y + self._scrollY) / self.rowHeight)
	if index < 0 or index >= self.items.len or not self.canSelect(self.items[index]) then
		self._pressItem = null
		self.select null
		return
	end if
	item = self.items[index]
	now = rl.GetTime
	isDouble = refEquals(item, self._pressItem) and now - self._pressTime < 0.4
	self._pressItem = item
	self._pressTime = now
	self.select index
	if isDouble then
		self._pressItem = null
		self.onOpen
	end if
end function

ListBox.render = function(context)
	bounds = self.relativeTo(context.root)
	if self._newPress then self._handlePress bounds
	if self.scrollBar != null then self.scrollBar.contentSize = self.items.len * self.rowHeight
	colors = context.colors
	rl.DrawRectangle bounds.x, bounds.y, bounds.width, bounds.height, colors.fieldBackground
	rl.DrawRectangleLines bounds.x, bounds.y, bounds.width, bounds.height, colors.fieldBorder
	scrollY = self._scrollY
	first = floor(scrollY / self.rowHeight)
	last = mathUtil.min(floor((scrollY + bounds.height) / self.rowHeight), self.items.len - 1)
	rl.BeginScissorMode bounds.x + 1, bounds.y + 1, bounds.width - 2, bounds.height - 2
	for i in range(first, last, 1)
		r = Rect.MakeXYWH(bounds.x, bounds.y + i * self.rowHeight - scrollY, bounds.width, self.rowHeight)
		if i == self.selected then
			rl.DrawRectangle r.x, r.y, r.width, r.height, colors.textSelection
		end if
		self.drawItem context, self.items[i], r
	end for
	rl.EndScissorMode
end function

//----------------------------------------------------------------------
// EditField: a single-line text edit field.  On a mouse press, the app should
// call context.setFocus with this field, and then its captureMouse method.
EditField = new Control
EditField.name = "EditField"
EditField.canFocus = true
EditField.text = ""
EditField.font = "SmallSystem"
EditField.maxLength = null  // most characters the user can enter; null = no limit
EditField.readOnly = false  // if true, the user can select and copy, but not change, the text
EditField.onChange = null   // function called after each change by the user
EditField.onDone = null     // function called when editing ends (focus is lost)
EditField.padding = 6       // space between the sides of the field and the text
// The selection runs between cursor and anchor, in either order.  Both are
// character positions, from 0 to text.len; when equal, nothing is selected.
EditField.cursor = 0
EditField.anchor = 0
EditField.trackingMouse = false
EditField._scrollX = 0      // how far the text is scrolled to the left
EditField._newPress = false // true when there's a mouse press yet to be handled
EditField._pressX = 0       // where and when the mouse was last pressed
EditField._pressY = 0
EditField._pressTime = -1
EditField._clicks = 0       // 1 for a single click, 2 for double, 3 for triple
EditField._dragging = false // true once the mouse has moved enough since the press
EditField._blinkStart = 0
EditField._originalText = ""  // text to go back to if the user presses Escape

EditField.setText = function(newText)
	self.text = "" + newText  // (also converts a number to a string, or null to "")
	self._fixSelection
end function

EditField.gainFocus = function
	self._originalText = self.text
	self._blinkStart = rl.GetTime
	// Discard anything typed before now.
	while rl.GetCharPressed
	end while
end function

EditField.loseFocus = function
	self.trackingMouse = false
	self._newPress = false
	self._scrollX = 0
	self.onDone
end function

// Keep the cursor and anchor valid, even if the text was changed by other code.
EditField._fixSelection = function
	if self.cursor > self.text.len then self.cursor = self.text.len
	if self.anchor > self.text.len then self.anchor = self.text.len
end function

// Get the selection as [start, stop], with start <= stop.
EditField._selection = function
	if self.anchor < self.cursor then return [self.anchor, self.cursor]
	return [self.cursor, self.anchor]
end function

EditField._moveCursor = function(pos, extendSelection=false)
	self.cursor = pos
	if not extendSelection then self.anchor = pos
	self._blinkStart = rl.GetTime
end function

// Replace the selected text (if any) with the given string, or as much of it
// as fits, on behalf of the user.
EditField._insert = function(s)
	if self.readOnly then return
	sel = self._selection
	before = self.text[:sel[0]]
	after = self.text[sel[1]:]
	if self.maxLength != null then
		room = self.maxLength - before.len - after.len
		if room < 0 then room = 0
		s = s[:room]
	end if
	oldText = self.text
	self.text = before + s + after
	self._moveCursor before.len + s.len
	if self.text != oldText then self.onChange
end function

//	Keyboard

EditField.handleKeys = function(context)
	self._fixSelection
	self._handlePress context
	command = keyMap.commandDown

	typed = ""
	while true
		code = rl.GetCharPressed
		if code == 0 then break
		if not _isControlChar(code) then typed += char(code)
	end while
	if typed and not command then self._insert typed

	self._handleArrows command
	if keyMap.keyTyped(rl.KEY_BACKSPACE) then self._delete -1, command
	if keyMap.keyTyped(rl.KEY_DELETE) then self._delete 1, command

	self._handleEndKeys context
end function

// Handle the keys that finish editing: Enter, or Escape to also undo it.
EditField._handleEndKeys = function(context)
	if rl.IsKeyPressed(rl.KEY_ESCAPE) then
		if self.text != self._originalText and not self.readOnly then
			self.setText self._originalText
			self.onChange
		end if
		context.setFocus null
	else if rl.IsKeyPressed(rl.KEY_ENTER) or rl.IsKeyPressed(rl.KEY_KP_ENTER) then
		context.setFocus null
	end if
end function

// Get the part of some pasted text (or null) that's suitable for this field.
EditField._cleanPaste = function(s)
	return _toSingleLine(s)
end function

EditField.canDoCommand = function(command)
	if self.readOnly and command != "copy" and command != "selectAll" then return false
	if command == "paste" then return self._cleanPaste(rl.GetClipboardText) != ""
	if command == "selectAll" then return self.text != ""
	if ["cut", "copy", "delete"].indexOf(command) == null then return false
	return self.cursor != self.anchor
end function

EditField.doCommand = function(command)
	if self.readOnly and command != "copy" and command != "selectAll" then return
	self._fixSelection
	if command == "selectAll" then
		self.anchor = 0
		self._moveCursor self.text.len, true
	else if command == "paste" then
		s = self._cleanPaste(rl.GetClipboardText)
		if s then self._insert s
	else if self.cursor != self.anchor then
		sel = self._selection
		if command == "cut" or command == "copy" then
			rl.SetClipboardText self.text[sel[0]:sel[1]]
		end if
		if command == "cut" or command == "delete" then self._insert ""
	end if
end function

// Handle Home, End, and the up and down arrows.
EditField._handleRowKeys = function(command)
	shift = keyMap.shiftDown
	if keyMap.keyTyped(rl.KEY_HOME) or keyMap.keyTyped(rl.KEY_UP) then
		self._moveCursor 0, shift
	end if
	if keyMap.keyTyped(rl.KEY_END) or keyMap.keyTyped(rl.KEY_DOWN) then
		self._moveCursor self.text.len, shift
	end if
end function

EditField._handleArrows = function(command)
	self._handleRowKeys command
	shift = keyMap.shiftDown
	for direction in [-1, 1]
		key = rl.KEY_LEFT
		if direction > 0 then key = rl.KEY_RIGHT
		if not keyMap.keyTyped(key) then continue
		pos = self.cursor
		sel = self._selection
		hadSelection = sel[0] < sel[1]
		if hadSelection and not shift then pos = sel[direction > 0]
		// A plain arrow key with text selected only collapses the selection.
		if shift or command or keyMap.altDown or not hadSelection then
			pos = self._step(pos, direction, command)
		end if
		self._moveCursor pos, shift
	end for
end function

// Delete the selection; or if there is none, then whatever is next to the cursor
// in the given direction.
EditField._delete = function(direction, command)
	if self.readOnly then return
	if self.anchor == self.cursor then
		self.anchor = self._step(self.cursor, direction, command)
	end if
	self._insert ""
end function

// Find where an arrow key would go from the given position: all the way with
// Command, by a word with Alt, and otherwise by one character.
EditField._step = function(pos, direction, command)
	limit = 0
	if direction > 0 then limit = self.text.len
	if command or pos == limit then return limit
	if not keyMap.altDown then return pos + direction
	// Skip any spaces and punctuation, and then the word after that.
	for inWord in [false, true]
		while pos != limit
			c = self.text[pos - (direction < 0)]  // character we'd move over
			if (_charKind(c) == "word") != inWord then break
			pos += direction
		end while
	end for
	return pos
end function

//	Mouse

EditField.captureMouse = function
	x = rl.GetMouseX
	y = rl.GetMouseY
	now = rl.GetTime
	if self._clicks > 0 and now - self._pressTime < 0.4 and
	  abs(x - self._pressX) < 5 and abs(y - self._pressY) < 5 then
		if self._clicks < 3 then self._clicks += 1
	else
		self._clicks = 1
	end if
	self._pressX = x
	self._pressY = y
	self._pressTime = now
	self._dragging = false
	self.trackingMouse = true
	self._newPress = true  // (we need the context to do the rest)
end function

// Get the X position, on screen, of the start of the text.
EditField._textX = function(context)
	return self.x + context.root.x + self.padding - round(self._scrollX)
end function

// Get the X position, on screen, of the given character position.
EditField._positionX = function(context, pos)
	return self._textX(context) + context.fonts[self.font].width(self.text[:pos])
end function

// Find the character position nearest to the given point on screen.  (With only a
// single line, y doesn't matter.)
EditField._positionAt = function(context, x, y)
	return _nearestPosition(context.fonts[self.font], self.text, x - self._textX(context))
end function

// Handle a new mouse press, if there is one.
EditField._handlePress = function(context)
	if not self._newPress then return
	self._newPress = false
	pos = self._positionAt(context, self._pressX, self._pressY)
	if keyMap.shiftDown then
		self._clicks = 1
		self._moveCursor pos, true
	else if self._clicks == 1 then
		self._moveCursor pos
	else if self._clicks == 2 then
		self._selectWord context, pos
	else
		self._selectLine pos
	end if
end function

// Select the line that was triple-clicked, given the position nearest the mouse.
EditField._selectLine = function(pos)
	self.anchor = 0
	self._moveCursor self.text.len, true
end function

// Select the word that was double-clicked, given the position nearest the mouse.
// (Or if it's not on a word, then the run of spaces or punctuation there.)
EditField._selectWord = function(context, pos)
	if self.text == "" then return
	// The character under the mouse may be on either side of that position.
	atEnd = pos == self.text.len or self.text[pos] == char(10)
	if pos > 0 and (atEnd or self._pressX < self._positionX(context, pos)) then pos -= 1
	kind = _charKind(self.text[pos])
	start = pos
	while start > 0 and _charKind(self.text[start-1]) == kind
		start -= 1
	end while
	stop = pos + 1
	while stop < self.text.len and _charKind(self.text[stop]) == kind
		stop += 1
	end while
	self.anchor = start
	self._moveCursor stop, true
end function

EditField._trackDrag = function(context, bounds)
	x = rl.GetMouseX
	if abs(x - self._pressX) > 2 then self._dragging = true
	// (After a double or triple click, just keep what that selected.)
	if self._dragging and self._clicks == 1 then
		// Past either end, scroll; the further past it, the faster.
		past = 0
		if x < bounds.x then past = x - bounds.x
		if x > bounds.maxX then past = x - bounds.maxX
		self._scrollX += past * 10 * rl.GetFrameTime
		self._limitScroll context
		self._moveCursor self._positionAt(context, x - past, 0), true
	end if
	if not rl.IsMouseButtonDown then self.trackingMouse = false
end function

//	Drawing

// Don't scroll past the start of the text, or leave needless space after it.
EditField._limitScroll = function(context)
	limit = context.fonts[self.font].width(self.text) - (self.width - self.padding*2)
	if self._scrollX > limit then self._scrollX = limit
	if self._scrollX < 0 then self._scrollX = 0
end function

EditField._scrollToCursor = function(context)
	cursorX = context.fonts[self.font].width(self.text[:self.cursor])
	viewWidth = self.width - self.padding*2
	if self._scrollX > cursorX then self._scrollX = cursorX
	if self._scrollX < cursorX - viewWidth then self._scrollX = cursorX - viewWidth
	self._limitScroll context
end function

EditField.render = function(context)
	bounds = self.relativeTo(context.root)
	self._fixSelection
	self._handlePress context
	if self.trackingMouse then self._trackDrag context, bounds
	if self.hasFocus then self._scrollToCursor context

	colors = context.colors
	borderColor = colors.fieldBorder
	if self.hasFocus then borderColor = colors.accent
	// (A read-only field has no background, so it doesn't look like a place to type.)
	if not self.readOnly then
		rl.DrawRectangle bounds.x, bounds.y, bounds.width, bounds.height, colors.fieldBackground
	end if
	rl.DrawRectangleLines bounds.x, bounds.y, bounds.width, bounds.height, borderColor

	font = context.fonts[self.font]
	size = font.defaultSize
	x = self._textX(context)
	y = round(bounds.centerY - size/2)
	rl.BeginScissorMode bounds.x + 1, bounds.y + 1, bounds.width - 2, bounds.height - 2
	sel = self._selection
	if self.hasFocus and sel[0] < sel[1] then
		startX = round(x + font.width(self.text[:sel[0]]))
		stopX = round(x + font.width(self.text[:sel[1]]))
		rl.DrawRectangle startX, y - 2, stopX - startX, size + 4, colors.textSelection
	end if
	font.print self.text, x, y, size, colors.text
	// (Show the cursor only when nothing is selected.)
	if self.hasFocus and sel[0] == sel[1] and (rl.GetTime - self._blinkStart) % 1 < 0.5 then
		cursorX = round(x + font.width(self.text[:self.cursor]))
		rl.DrawRectangle cursorX, y - 2, 1, size + 4, colors.text
	end if
	rl.EndScissorMode
end function

//	Helper functions for EditField

_isControlChar = function(code)
	return code < 32 or 127 <= code < 160
end function

// Classify a character, for finding the ends of words.  Anything beyond ASCII
// is assumed to be a letter.
_charKind = function(c)
	if c == char(10) then return "line break"
	if c == " " or c.code == 160 then return "space"
	if c == "_" or "0" <= c <= "9" or c.lower != c.upper or c.code > 127 then return "word"
	return "punctuation"
end function

// Prepare pasted text (or null) for a single-line field: line breaks and tabs
// become spaces, and other control characters are dropped.
_toSingleLine = function(s)
	if s == null then return ""
	result = []
	for c in s.replace(char(13) + char(10), " ")
		if c == char(9) or c == char(10) or c == char(13) then c = " "
		if not _isControlChar(c.code) then result.push c
	end for
	return result.join("")
end function

// Find the position in the given string (0 to its length) that's drawn nearest to x,
// where x is relative to the start of the string.
_nearestPosition = function(font, s, x)
	// Do a binary search for the last position that's not to the right of x.
	low = 0
	high = s.len
	while low < high
		mid = ceil((low + high) / 2)
		if font.width(s[:mid]) <= x then low = mid else high = mid - 1
	end while
	if low == s.len then return low
	middle = (font.width(s[:low]) + font.width(s[:low+1])) / 2
	return low + (x >= middle)
end function

//----------------------------------------------------------------------
// MultiLineEditField: a text edit field with any number of lines, separated by
// char(10).  Lines too long to fit are wrapped, and a scroll bar appears when it's
// needed.  Enter starts a new line; Escape finishes editing, but (unlike in an
// EditField) keeps the changes, since there may be a lot of them.
MultiLineEditField = new EditField
MultiLineEditField.name = "MultiLineEditField"
MultiLineEditField.wantsEnter = function
	return not self.readOnly
end function
MultiLineEditField.scrollBarWidth = 14
MultiLineEditField.wheelSpeed = 16  // how far to scroll for each unit of mouse wheel motion
MultiLineEditField._bar = null      // our ScrollBar; see _updateLayout
MultiLineEditField._theFont = null  // the actual Font we're using
// How the text is broken into rows, as a list of maps with `start` and `stop` (positions
// in the text), and `wraps`: whether the same line continues on the next row.  This is
// valid for the text and size that follow; use _getRows to be sure it's up to date.
MultiLineEditField._rows = null
MultiLineEditField._rowsText = null
MultiLineEditField._rowsSize = null
// Where the up and down arrows try to put the cursor, relative to the start of the text
// (so it stays in the same column, even after going through a shorter row); or null.
MultiLineEditField._goalX = null
MultiLineEditField._mustReveal = false  // true when we should scroll to the cursor

//	Rows

// Get ready to use the methods below.  Call this first on any keyboard, mouse, or
// drawing event.
MultiLineEditField._updateLayout = function(context)
	self._theFont = context.fonts[self.font]
	if self._bar == null then self._bar = new ScrollBar
	self._bar.setXYWH self.maxX - self.scrollBarWidth, self.y, self.scrollBarWidth, self.height
	self._getRows
end function

MultiLineEditField.rowHeight = function
	return round(self._theFont.defaultSize * 1.3)
end function

MultiLineEditField._getRows = function
	size = [self.width, self.height]
	if self._rows != null and self._rowsText == self.text and self._rowsSize == size then
		return self._rows
	end if
	width = self.width - self.padding * 2
	self._rows = self._breakRows(width)
	if self._contentHeight > self.height then
		// Make room for the scroll bar.
		self._rows = self._breakRows(width - self.scrollBarWidth)
	end if
	self._rowsText = self.text
	self._rowsSize = size
	self._bar.contentSize = self._contentHeight
	self._bar.scrollTo self._bar.scroll
	return self._rows
end function

MultiLineEditField._contentHeight = function
	return self._rows.len * self.rowHeight + self.padding * 2
end function

MultiLineEditField._breakRows = function(maxWidth)
	rows = []
	lines = self.text.split(char(10))
	if not lines then lines = [""]
	start = 0
	for line in lines
		self._wrapLine rows, line, start, maxWidth
		start += line.len + 1
	end for
	return rows
end function

// Add the rows for one line, given its position in the text.  This breaks it after
// spaces where possible, or else within a word.
MultiLineEditField._wrapLine = function(rows, line, lineStart, maxWidth)
	font = self._theFont
	spaceWidth = font.width(" ")
	rowStart = 0
	rowWidth = 0
	pos = 0
	for word in line.split(" ")
		wordWidth = font.width(word)
		if rowWidth > 0 and rowWidth + wordWidth > maxWidth then
			rows.push {"start": lineStart + rowStart, "stop": lineStart + pos, "wraps": true}
			rowStart = pos
			rowWidth = 0
		end if
		while wordWidth > maxWidth and word.len > 1
			count = 1
			while font.width(word[:count+1]) <= maxWidth
				count += 1
			end while
			rows.push {"start": lineStart + pos, "stop": lineStart + pos + count, "wraps": true}
			pos += count
			rowStart = pos
			word = word[count:]
			wordWidth = font.width(word)
		end while
		rowWidth += wordWidth + spaceWidth
		pos += word.len + 1
	end for
	rows.push {"start": lineStart + rowStart, "stop": lineStart + line.len, "wraps": false}
end function

// Get the index of the row that contains the given position.  (The position where a
// line wraps is considered the start of the second row, not the end of the first.)
MultiLineEditField._rowIndex = function(pos)
	rows = self._getRows
	low = 0
	high = rows.len - 1
	while low < high
		mid = ceil((low + high) / 2)
		if rows[mid].start <= pos then low = mid else high = mid - 1
	end while
	return low
end function

// Get the last position that is on the given row.
MultiLineEditField._rowEnd = function(row)
	return row.stop - row.wraps
end function

// Get where a position appears on its row, relative to the start of the text.
MultiLineEditField._xInRow = function(pos)
	row = self._getRows[self._rowIndex(pos)]
	return self._theFont.width(self.text[row.start:pos])
end function

// Find the position on the given row that's nearest to x (relative to the start of
// the text).
MultiLineEditField._positionInRow = function(row, x)
	return row.start + _nearestPosition(self._theFont, self.text[row.start:self._rowEnd(row)], x)
end function

//	Keyboard

MultiLineEditField.handleKeys = function(context)
	self._updateLayout context
	super.handleKeys context
end function

MultiLineEditField._handleEndKeys = function(context)
	if rl.IsKeyPressed(rl.KEY_ESCAPE) then
		context.setFocus null
	else if keyMap.keyTyped(rl.KEY_ENTER) or keyMap.keyTyped(rl.KEY_KP_ENTER) then
		self._insert char(10)
	end if
end function

MultiLineEditField._moveCursor = function(pos, extendSelection=false)
	super._moveCursor pos, extendSelection
	self._goalX = null
	self._mustReveal = true
end function

MultiLineEditField._handleRowKeys = function(command)
	shift = keyMap.shiftDown
	for direction in [-1, 1]
		rowEndKey = rl.KEY_HOME
		arrowKey = rl.KEY_UP
		pageKey = rl.KEY_PAGE_UP
		textEnd = 0
		if direction > 0 then
			rowEndKey = rl.KEY_END
			arrowKey = rl.KEY_DOWN
			pageKey = rl.KEY_PAGE_DOWN
			textEnd = self.text.len
		end if
		if keyMap.keyTyped(rowEndKey) then
			pos = textEnd
			if not command then pos = self._endOfRow(self.cursor, direction)
			self._moveCursor pos, shift
		end if
		if keyMap.keyTyped(arrowKey) then
			if command then self._moveCursor textEnd, shift else self._moveByRows direction, shift
		end if
		if keyMap.keyTyped(pageKey) then
			pageRows = mathUtil.max(1, floor(self.height / self.rowHeight) - 1)
			self._moveByRows direction * pageRows, shift
		end if
	end for
end function

// Get the start (direction -1) or end (1) of the row containing the given position.
MultiLineEditField._endOfRow = function(pos, direction)
	row = self._getRows[self._rowIndex(pos)]
	if direction < 0 then return row.start
	return self._rowEnd(row)
end function

// Move the cursor up (if count is negative) or down by some number of rows; or if
// there aren't that many, to the start or end of the text.
MultiLineEditField._moveByRows = function(count, extendSelection)
	pos = self.cursor
	if not extendSelection then pos = self._selection[count > 0]
	goalX = self._goalX
	if goalX == null then goalX = self._xInRow(pos)
	rows = self._getRows
	index = self._rowIndex(pos) + count
	if index < 0 then
		pos = 0
	else if index >= rows.len then
		pos = self.text.len
	else
		pos = self._positionInRow(rows[index], goalX)
	end if
	self._moveCursor pos, extendSelection
	self._goalX = goalX
end function

// With Command, the left and right arrows go to the end of the row.
MultiLineEditField._step = function(pos, direction, command)
	if command then return self._endOfRow(pos, direction)
	return super._step(pos, direction, false)
end function

// Line breaks are kept, but tabs become spaces (since we can't draw them), and other
// control characters are dropped.
MultiLineEditField._cleanPaste = function(s)
	if s == null then return ""
	s = s.replace(char(13) + char(10), char(10)).replace(char(13), char(10))
	s = s.replace(char(9), "    ")
	result = []
	for c in s
		if c == char(10) or not _isControlChar(c.code) then result.push c
	end for
	return result.join("")
end function

//	Mouse

MultiLineEditField._positionX = function(context, pos)
	return self._textX(context) + self._xInRow(pos)
end function

MultiLineEditField._positionAt = function(context, x, y)
	rows = self._getRows
	index = floor((y - self._textY(context)) / self.rowHeight)
	index = mathUtil.clamp(index, 0, rows.len - 1)
	return self._positionInRow(rows[index], x - self._textX(context))
end function

// Get the Y position, on screen, of the top of the first row.
MultiLineEditField._textY = function(context)
	return self.y + context.root.y + self.padding - self._bar.scroll
end function

MultiLineEditField._handlePress = function(context)
	if not self._newPress then return
	barBounds = self._bar.relativeTo(context.root)
	if self._bar.maxScroll > 0 and barBounds.contains(self._pressX, self._pressY) then
		self._newPress = false
		self._clicks = 0
		self.trackingMouse = false
		self._bar.captureMouse
		return
	end if
	super._handlePress context
end function

MultiLineEditField._selectWord = function(context, pos)
	row = self._getRows[self._rowIndex(pos)]
	if row.start == row.stop then
		self._moveCursor pos  // (a blank line)
		return
	end if
	// (A press in the left margin counts as on the first character.)
	self._pressX = mathUtil.max(self._pressX, self._textX(context))
	super._selectWord context, pos
end function

// Select the whole line, even if it's wrapped onto several rows.
MultiLineEditField._selectLine = function(pos)
	start = pos
	while start > 0 and self.text[start-1] != char(10)
		start -= 1
	end while
	stop = pos
	while stop < self.text.len and self.text[stop] != char(10)
		stop += 1
	end while
	self.anchor = start
	self._moveCursor stop, true
end function

MultiLineEditField._trackDrag = function(context, bounds)
	x = rl.GetMouseX
	y = rl.GetMouseY
	if abs(x - self._pressX) > 2 or abs(y - self._pressY) > 2 then self._dragging = true
	if self._dragging and self._clicks == 1 then
		// Past the top or bottom, scroll; the further past it, the faster.
		past = 0
		if y < bounds.y then past = y - bounds.y
		if y >= bounds.maxY then past = y - bounds.maxY + 1
		distance = ceil(abs(past) * 10 * rl.GetFrameTime)
		self._bar.scrollTo self._bar.scroll + sign(past) * distance
		self._moveCursor self._positionAt(context, x, y - past), true
		self._mustReveal = false  // (we've already scrolled as much as we want)
	end if
	if not rl.IsMouseButtonDown then self.trackingMouse = false
end function

// Scroll with the mouse wheel (or trackpad), if the mouse is over us.
MultiLineEditField._trackWheel = function(context, bounds)
	if self._bar.trackingMouse or not bounds.contains(rl.GetMousePosition) then return
	if context.isBlocked(self) then return
	self._bar.scrollTo self._bar.scroll - rl.GetMouseWheelMoveV.y * self.wheelSpeed
end function

//	Drawing

MultiLineEditField.render = function(context)
	bounds = self.relativeTo(context.root)
	self._fixSelection
	self._updateLayout context
	self._handlePress context
	if self.trackingMouse then self._trackDrag context, bounds
	self._trackWheel context, bounds
	rowHeight = self.rowHeight
	if self.hasFocus and self._mustReveal then
		self._bar.reveal self._rowIndex(self.cursor) * rowHeight, rowHeight + self.padding * 2
	end if
	self._mustReveal = false

	colors = context.colors
	if not self.readOnly then
		rl.DrawRectangle bounds.x, bounds.y, bounds.width, bounds.height, colors.fieldBackground
	end if
	rl.BeginScissorMode bounds.x + 1, bounds.y + 1, bounds.width - 2, bounds.height - 2
	font = self._theFont
	size = font.defaultSize
	x = self._textX(context)
	top = self._textY(context)
	sel = self._selection
	hasSelection = self.hasFocus and sel[0] < sel[1]
	rows = self._getRows
	first = mathUtil.max(0, floor((bounds.y - top) / rowHeight))
	last = mathUtil.min(rows.len - 1, floor((bounds.maxY - top) / rowHeight))
	for i in range(first, last, 1)
		row = rows[i]
		y = top + i * rowHeight + round((rowHeight - size) / 2)
		if hasSelection and sel[0] <= row.stop and sel[1] > row.start then
			start = mathUtil.max(sel[0], row.start)
			stop = mathUtil.min(sel[1], row.stop)
			startX = round(x + font.width(self.text[row.start:start]))
			stopX = round(x + font.width(self.text[row.start:stop]))
			// Show it when a line break is selected, too.
			if sel[1] > row.stop and not row.wraps then stopX += 5
			rl.DrawRectangle startX, top + i * rowHeight, stopX - startX, rowHeight, colors.textSelection
		end if
		font.print self.text[row.start:row.stop], x, y, size, colors.text
	end for
	// (Show the cursor only when nothing is selected.)
	if self.hasFocus and not hasSelection and (rl.GetTime - self._blinkStart) % 1 < 0.5 then
		// (Spaces at the end of a row may go past the edge, but keep the cursor in view.)
		cursorX = mathUtil.min(round(x + self._xInRow(self.cursor)), bounds.maxX - 2)
		rl.DrawRectangle cursorX, top + self._rowIndex(self.cursor) * rowHeight, 1, rowHeight, colors.text
	end if
	rl.EndScissorMode

	if self._bar.maxScroll > 0 then self._bar.render context else self._bar.trackingMouse = false
	borderColor = colors.fieldBorder
	if self.hasFocus then borderColor = colors.accent
	rl.DrawRectangleLines bounds.x, bounds.y, bounds.width, bounds.height, borderColor
end function

//----------------------------------------------------------------------
// MenuItem: one line of a Menu, normally created by Menu.addItem.
//
// isEnabled and isChecked may each be either a plain value, or a function that
// returns one (in which case, they're always up to date).
MenuItem = {}
MenuItem.text = ""
MenuItem.action = null         // function to call; if null, the item is disabled
MenuItem.isEnabled = true
MenuItem.isChecked = false
MenuItem.isSeparator = false   // true for just a line between other items
MenuItem.height = 24
// The shortcut is a character to type along with Control or Command.
MenuItem.shortcut = null
MenuItem.shortcutShift = false // whether the shortcut also needs Shift
MenuItem.repeats = false       // whether holding down the shortcut repeats it
MenuItem.shortcutLabel = ""    // text to show for the shortcut
// Raylib codes of any keys (such as Delete) that do the same thing by themselves.
// These work only when no control has the focus, since it might use them for typing.
MenuItem.keys = []
MenuItem.inDialogs = false     // whether the shortcut works while a Dialog is open

// Make an item.  The shortcut may be a character, like "Z", or that with Shift,
// like "Shift+Z".
MenuItem.Make = function(text, shortcut=null, action=null)
	item = new self
	item.text = text
	item.action = @action
	if shortcut then
		item.shortcut = shortcut[-1].lower
		item.shortcutShift = shortcut.len > 1
		item.shortcutLabel = _commandKeyName + "+" + shortcut.upper
		if item.shortcutShift then
			item.shortcutLabel = "Shift+" + _commandKeyName + "+" + shortcut[-1].upper
		end if
	end if
	return item
end function

// Find whether the user can choose this item now.
MenuItem.canChoose = function
	return not self.isSeparator and @self.action != null and self.isEnabled
end function

MenuItem.shortcutTyped = function
	if self.shortcut == null or self.shortcutShift != keyMap.shiftDown then return false
	if self.repeats then return keyMap.typed(self.shortcut)
	return rl.IsKeyPressed(keyMap.codeForChar(self.shortcut))
end function

// Find whether any of our `keys` was just pressed.
MenuItem.keyPressed = function
	for code in self.keys
		if rl.IsKeyPressed(code) then return true
	end for
	return false
end function

_commandKeyName = "Ctrl"
if version.get("platform", "")[:5] == "macOS" then _commandKeyName = "Cmd"

//----------------------------------------------------------------------
// Menu: a list of items that pops up on top of the other controls.  This takes
// care of its appearance, and which item is highlighted; see MenuBar for the
// rest.
Menu = new Control
Menu.name = "Menu"
Menu.title = ""
Menu.font = "SmallSystem"
Menu.items = null
Menu.highlighted = null   // the MenuItem under the mouse, if it can be chosen
Menu.leftMargin = 26      // space to the left of the text (for a checkmark)
Menu.rightMargin = 14
Menu.shortcutGap = 32     // least space between the text and the shortcuts
Menu.verticalPadding = 4  // space above the first item, and below the last

Menu.Make = function(title)
	menu = super.Make(title)
	menu.title = title
	menu.items = []
	return menu
end function

// Add an item to the end of the menu, and return it.  See MenuItem.Make.
Menu.addItem = function(text, shortcut=null, action=null)
	item = MenuItem.Make(text, shortcut, @action)
	self.items.push item
	return item
end function

Menu.addSeparator = function
	item = new MenuItem
	item.isSeparator = true
	item.height = 9
	self.items.push item
end function

// Set our size to fit the items, and our position to that given, or as near
// as we can get without going off the right side of the window.
Menu.place = function(context, x, y)
	font = context.fonts[self.font]
	textWidth = 0
	shortcutWidth = 0
	height = self.verticalPadding * 2
	for item in self.items
		textWidth = mathUtil.max(textWidth, font.width(item.text))
		if item.shortcutLabel then
			shortcutWidth = mathUtil.max(shortcutWidth, font.width(item.shortcutLabel) + self.shortcutGap)
		end if
		height += item.height
	end for
	width = ceil(self.leftMargin + textWidth + shortcutWidth + self.rightMargin)
	x = mathUtil.max(0, mathUtil.min(x, context.root.width - width))
	self.setXYWH x, y, width, height
end function

// Get the item at the given screen position, or null if none.
Menu.itemAt = function(context, xy)
	bounds = self.relativeTo(context.root)
	if not bounds.contains(xy) then return null
	y = bounds.y + self.verticalPadding
	for item in self.items
		if y <= xy.y < y + item.height then return item
		y += item.height
	end for
	return null
end function

// Highlight the given item, or nothing if it's null or can't be chosen.
Menu.highlight = function(item)
	self.highlighted = null
	if item != null and item.canChoose then self.highlighted = item
end function

// Move the highlight up (-1) or down (1) to the next item that can be chosen,
// wrapping around at the ends.
Menu.moveHighlight = function(direction)
	count = self.items.len
	index = -1
	if direction < 0 then index = count
	for i in self.items.indexes
		if refEquals(self.items[i], self.highlighted) then index = i
	end for
	for i in range(1, count, 1)
		item = self.items[(index + direction * i + count) % count]
		if not item.canChoose then continue
		self.highlighted = item
		return
	end for
end function

Menu.render = function(context)
	r = self.relativeTo(context.root)
	colors = context.colors
	font = context.fonts[self.font]
	size = font.defaultSize
	rl.DrawRectangle r.x + 3, r.y + 3, r.width, r.height, "#00000050"  // (shadow)
	rl.DrawRectangle r.x, r.y, r.width, r.height, colors.panel
	rl.DrawRectangleLines r.x, r.y, r.width, r.height, colors.fieldBorder
	y = r.y + self.verticalPadding
	for item in self.items
		middle = y + floor(item.height / 2)
		if item.isSeparator then
			rl.DrawRectangle r.x + 8, middle, r.width - 16, 1, colors.fieldBorder
		else
			color = colors.disabledText
			shortcutColor = color
			if item.canChoose then
				color = colors.text
				shortcutColor = colors.weakText
			end if
			if refEquals(item, self.highlighted) then
				rl.DrawRectangle r.x + 1, y, r.width - 2, item.height, colors.textSelection
			end if
			if item.isChecked then
				rl.DrawLineEx [r.x + 9, middle], [r.x + 12, middle + 4], 2, color
				rl.DrawLineEx [r.x + 12, middle + 4], [r.x + 18, middle - 4], 2, color
			end if
			textY = round(middle - size/2)
			font.print item.text, r.x + self.leftMargin, textY, size, color
			if item.shortcutLabel then
				x = r.maxX - self.rightMargin - font.width(item.shortcutLabel)
				font.print item.shortcutLabel, round(x), textY, size, shortcutColor
			end if
		end if
		y += item.height
	end for
end function

//----------------------------------------------------------------------
// MenuBar: a row of menu titles, and the menus that open from them.
//
// The user can either click a title and then click an item, or press on the
// title, drag to an item, and release.  While a menu is open, the arrow keys,
// Enter, and Escape work too.
//
// On each frame, the app should call:
//	trackMenus, before handling any other input (and skip that if it returns true)
//	handleShortcuts, before giving keys to the control with the focus
//	renderMenu, after rendering all the controls (so the menu is on top)
MenuBar = new Panel
MenuBar.name = "MenuBar"
MenuBar.color = "panelHeader"
MenuBar.font = "SmallSystem"
MenuBar.menus = null
MenuBar.openMenu = null    // the Menu now open, if any
MenuBar.leftMargin = 1     // space before the first title
MenuBar.titlePadding = 9   // space on each side of a title's text
MenuBar._lastMouse = null  // where the mouse was on the last frame, as [x, y]

MenuBar.Make = function(name, bounds)
	bar = super.Make(name, bounds)
	bar.menus = []
	return bar
end function

// Add a new menu to the right of any others, and return it.
MenuBar.addMenu = function(title)
	menu = Menu.Make(title)
	menu.font = self.font
	self.menus.push menu
	return menu
end function

// Get the bounds of a menu's title, relative to context.root.
MenuBar.titleBounds = function(context, menu)
	font = context.fonts[self.font]
	x = self.x + self.leftMargin
	for m in self.menus
		width = round(font.width(m.title)) + self.titlePadding * 2
		if refEquals(m, menu) then return Rect.MakeXYWH(x, self.y, width, self.height)
		x += width
	end for
	return null
end function

// Get the menu whose title is at the given screen position, or null if none.
MenuBar.menuAt = function(context, xy)
	for menu in self.menus
		if self.titleBounds(context, menu).relativeTo(context.root).contains(xy) then return menu
	end for
	return null
end function

MenuBar.open = function(context, menu)
	// (This doesn't change the focus, since that's what edit commands act on.)
	if menu.items.len == 0 then return
	menu.highlighted = null
	self.openMenu = menu
	self._place context
end function

MenuBar.close = function
	self.openMenu = null
end function

// Put the open menu just below its title.
MenuBar._place = function(context)
	bounds = self.titleBounds(context, self.openMenu)
	self.openMenu.place context, bounds.x, bounds.maxY
end function

// Close the menu, and then do what the given item says.
MenuBar._choose = function(item)
	self.close
	item.action
end function

// Handle the mouse and keyboard as needed for the menus.  Returns true if there
// is (or just was) a menu open, in which case nothing else should respond to them.
MenuBar.trackMenus = function(context, mouse)
	mouseMoved = [mouse.x, mouse.y] != self._lastMouse
	self._lastMouse = [mouse.x, mouse.y]
	pressed = rl.IsMouseButtonPressed
	if self.openMenu == null then
		if not pressed then return false
		menu = self.menuAt(context, mouse)
		if menu == null then return false
		self.open context, menu
		return true
	end if

	self._place context  // (in case the window size has changed)
	titleMenu = self.menuAt(context, mouse)
	inMenu = self.openMenu.relativeTo(context.root).contains(mouse)
	if pressed and not inMenu then
		// A click on the open menu's own title closes it, as does one elsewhere.
		if titleMenu == null or refEquals(titleMenu, self.openMenu) then
			self.close
		else
			self.open context, titleMenu
		end if
		return true
	end if
	// (Only when the mouse moves, so that it doesn't fight with the arrow keys.)
	if mouseMoved then
		if titleMenu != null and not refEquals(titleMenu, self.openMenu) then
			self.open context, titleMenu
			inMenu = false
		end if
		self.openMenu.highlight self.openMenu.itemAt(context, mouse)
	end if
	if rl.IsMouseButtonReleased then
		item = self.openMenu.itemAt(context, mouse)
		if item != null and item.canChoose then
			self._choose item
		else if not inMenu and titleMenu == null then
			self.close
		end if
		return true
	end if
	self._handleMenuKeys context
	return true
end function

// Handle keys while a menu is open.
MenuBar._handleMenuKeys = function(context)
	menu = self.openMenu
	if rl.IsKeyPressed(rl.KEY_ESCAPE) then
		self.close
	else if rl.IsKeyPressed(rl.KEY_ENTER) or rl.IsKeyPressed(rl.KEY_KP_ENTER) then
		if menu.highlighted != null then self._choose menu.highlighted
	else if keyMap.keyTyped(rl.KEY_UP) then
		menu.moveHighlight -1
	else if keyMap.keyTyped(rl.KEY_DOWN) then
		menu.moveHighlight 1
	else if keyMap.keyTyped(rl.KEY_LEFT) then
		self._openNext context, -1
	else if keyMap.keyTyped(rl.KEY_RIGHT) then
		self._openNext context, 1
	end if
end function

// Switch to the next menu to the left (-1) or right (1), wrapping around.
MenuBar._openNext = function(context, direction)
	for i in self.menus.indexes
		if not refEquals(self.menus[i], self.openMenu) then continue
		self.open context, self.menus[(i + direction + self.menus.len) % self.menus.len]
		return
	end for
end function

// If the user just typed the shortcut for a menu item, then do that (if it's
// enabled).  Returns true if we handled the key.
MenuBar.handleShortcuts = function(context)
	command = keyMap.commandDown
	if command then keyMap.refresh  // (in case the user has switched keyboard layouts)
	for menu in self.menus
		for item in menu.items
			if context.dialog != null and not item.inDialogs then continue
			typed = command and item.shortcutTyped
			if not typed and context.focus == null then typed = item.keyPressed
			if not typed then continue
			if item.canChoose then item.action
			return true
		end for
	end for
	return false
end function

MenuBar.render = function(context)
	super.render context
	font = context.fonts[self.font]
	for menu in self.menus
		r = self.titleBounds(context, menu).relativeTo(context.root)
		if refEquals(menu, self.openMenu) then
			rl.DrawRectangle r.x, r.y, r.width, r.height, context.colors.textSelection
		end if
		font.print menu.title, r.x + self.titlePadding, round(r.centerY - font.defaultSize/2),
		  font.defaultSize, context.colors.text
	end for
end function

MenuBar.renderMenu = function(context)
	if self.openMenu != null then self.openMenu.render context
end function

//----------------------------------------------------------------------
// Dialog: a window within the main window, with a title bar the user can drag it
// by, and controls positioned by a Layout.  It's modal: while a dialog is open,
// it gets all the input.
//
// In the layout, the root box is the area below the title bar, and the constants
// dialogWidth and dialogHeight are the size of the whole dialog (at first; and
// if it's resizable, also the smallest it can be).  Buttons named okBtn and
// cancelBtn close the dialog, as do the Enter and Escape keys.
//
// A dialog may open another on top of itself; context.dialog is the top one.
//
// On each frame while context.dialog is not null, the app should call its:
//	track, instead of handling any other mouse input
//	handleKeys, unless MenuBar.handleShortcuts returns true
//	render, after rendering everything else
Dialog = new Control
Dialog.name = "Dialog"
Dialog.title = ""
Dialog.layout = null
Dialog.controls = null
Dialog.resizable = false
Dialog.onOK = null           // function called after the user closes it with OK
Dialog.onCancel = null       // same, but with Cancel
Dialog.font = "SmallSystem"  // for the title
Dialog.titleBarHeight = 28
Dialog.gripSize = 16         // size of the area to drag, if resizable
Dialog._context = null       // the RenderContext we're open in, if any
Dialog._under = null         // the dialog that this one is on top of, if any
Dialog._dragging = null      // "move", "resize", or null
Dialog._dragOffset = null    // from the mouse to the corner it's dragging, as [x, y]

// Make a dialog from the given Layout.  See MakeControls for extraClasses.
Dialog.Make = function(title, layout, extraClasses=null)
	dialog = super.Make(title)
	dialog.title = title
	dialog.layout = layout
	dialog.width = layout.constants.dialogWidth
	dialog.height = layout.constants.dialogHeight
	dialog.controls = MakeControls(layout, extraClasses)
	for ctl in dialog.controls
		if ctl.name == "okBtn" then
			ctl.onClick = function
				dialog.finish true
			end function
		else if ctl.name == "cancelBtn" then
			ctl.onClick = function
				dialog.finish false
			end function
		end if
	end for
	return dialog
end function

// Get one of our controls by name.
Dialog.control = function(name)
	for ctl in self.controls
		if ctl.name == name then return ctl
	end for
	qa.assert false, "no control named " + name + " in dialog " + self.title
end function

// Show this dialog, in the center of the window.
Dialog.open = function(context)
	context.setFocus null
	self._under = context.dialog
	context.dialog = self
	self._context = context
	x = (context.root.width - self.width) / 2
	y = (context.root.height - self.height) / 2
	self._place x, y, self.width, self.height
end function

// Close this dialog, and then call onOK or onCancel.
Dialog.finish = function(ok)
	self._close
	if ok then self.onOK else self.onCancel
end function

Dialog._close = function
	self._context.setFocus null
	self._context.dialog = self._under
end function

// Set our bounds, and position our controls to match.
Dialog._place = function(x, y, width, height)
	// Don't let the title bar get out of reach.
	window = self._context.root
	x = mathUtil.clamp(x, 50 - width, window.width - 50)
	y = mathUtil.clamp(y, 0, mathUtil.max(0, window.height - self.titleBarHeight))
	self.setXYWH round(x), round(y), round(width), round(height)
	specs = self.layout.root.specs
	specs.left = self.x
	specs.top = self.y + self.titleBarHeight
	specs.width = self.width
	specs.height = self.height - self.titleBarHeight
	qa.assert self.layout.resolve, "invalid layout for dialog " + self.title
	for ctl in self.controls
		ctl.moveToBox
	end for
end function

// Handle all mouse input.
Dialog.track = function(context, mouse)
	if rl.IsMouseButtonPressed then self._press context, mouse
	if not rl.IsMouseButtonDown then self._dragging = null
	if self._dragging == "move" then
		self._place mouse.x + self._dragOffset[0], mouse.y + self._dragOffset[1],
		  self.width, self.height
	else if self._dragging == "resize" then
		width = mouse.x + self._dragOffset[0] - self.x
		height = mouse.y + self._dragOffset[1] - self.y
		self._place self.x, self.y,
		  mathUtil.max(width, self.layout.constants.dialogWidth),
		  mathUtil.max(height, self.layout.constants.dialogHeight)
	else if self.x > context.root.width - 50 or
	  self.y > context.root.height - self.titleBarHeight then
		// The main window must have gotten smaller.
		self._place self.x, self.y, self.width, self.height
	end if
end function

Dialog.handleKeys = function(context)
	enter = rl.IsKeyPressed(rl.KEY_ENTER) or rl.IsKeyPressed(rl.KEY_KP_ENTER)
	if context.focus != null and context.focus.wantsEnter then enter = false
	if rl.IsKeyPressed(rl.KEY_ESCAPE) then
		self.finish false
	else if enter then
		self.finish true
	else if context.focus != null then
		context.focus.handleKeys context
	end if
end function

Dialog._press = function(context, mouse)
	bounds = self.relativeTo(context.root)
	inside = bounds.contains(mouse)
	if inside and mouse.y < bounds.y + self.titleBarHeight then
		self._dragging = "move"
		self._dragOffset = [self.x - mouse.x, self.y - mouse.y]
	else if inside and self.resizable and mouse.x >= bounds.maxX - self.gripSize and
	  mouse.y >= bounds.maxY - self.gripSize then
		self._dragging = "resize"
		self._dragOffset = [self.maxX - mouse.x, self.maxY - mouse.y]
	else
		context.pressMouse self.controls, mouse
	end if
end function

Dialog.render = function(context)
	if self._under != null then self._under.render context
	r = self.relativeTo(context.root)
	colors = context.colors
	window = context.root
	// Dim everything else, to show that it can't be used now.
	rl.DrawRectangle window.x, window.y, window.width, window.height, "#00000060"
	rl.DrawRectangle r.x + 4, r.y + 4, r.width, r.height, "#00000050"  // (shadow)

	context.sourceFrames.DialogBG.render r
	rl.DrawRectangle r.x, r.y, r.width, self.titleBarHeight, colors.panelHeader
	rl.DrawRectangle r.x, r.y + self.titleBarHeight - 1, r.width, 1, colors.panelBorder
	font = context.fonts[self.font]
	font.printCentered self.title, r.centerX,
	  r.y + round((self.titleBarHeight - font.defaultSize) / 2), null, colors.text

	for ctl in self.controls
		ctl.render context
	end for

	if self.resizable then
		for offset in [4, 9, 14]
			rl.DrawLineEx [r.maxX - offset, r.maxY - 1], [r.maxX - 1, r.maxY - offset],
			  1, colors.fieldBorder
		end for
	end if
	rl.DrawRectangleLines r.x, r.y, r.width, r.height, colors.fieldBorder
end function

//----------------------------------------------------------------------
// Alert: a dialog that tells the user something, or asks a simple question.  Its
// layout is alert.grfon, in the theme folder.
Alert = new Dialog
Alert.name = "Alert"
Alert.onOther = null  // function called after the user closes it with the third button

// Make an alert, with a main message and (if not "") some details.  captions is a
// map with captions for any of the buttons "ok", "cancel", and "other"; there's
// no button for any that are missing.
Alert.Make = function(context, message, details="", captions=null)
	alert = super.Make("", LoadLayout(file.child(context.dirPath, "alert.grfon")))
	alert.control("MessageText").text = message
	alert.control("DetailsText").text = details
	if captions == null then captions = {"ok": "OK"}
	for key in ["ok", "cancel", "other"]
		button = alert.control(key + "Btn")
		if captions.hasIndex(key) then
			button.caption = captions[key]
		else
			alert.controls.remove alert.controls.indexOf(button)
		end if
	end for
	if captions.hasIndex("other") then
		alert.control("otherBtn").onClick = function
			alert._close
			alert.onOther
		end function
	end if
	return alert
end function

//----------------------------------------------------------------------
// Spinner: a control that draws a spinning symbol indicating to the
// user that the computer is hard at work doing something (and we don't
// know how long it will take).  No user interaction.
Spinner = new Control
Spinner.name = "Spinner"
Spinner.render = function(context)
	destR = self.relativeTo(context.root)
	frameNum = floor(time * 16) % 8
	context.sourceFrames["Spinner_" + frameNum].render destR
end function

//----------------------------------------------------------------------
// Creating controls from a Layout (see layout.ms)

// Standard control classes, by the name used for them in a layout file:
controlClasses = {
	"Panel": Panel,
	"MenuBar": MenuBar,
	"PushButton": PushButton,
	"FlatButton": FlatButton,
	"IconButton": IconButton,
	"StaticText": StaticText,
	"ScrollBar": ScrollBar,
	"ListBox": ListBox,
	"EditField": EditField,
	"MultiLineEditField": MultiLineEditField,
	"ToggleSwitch": ToggleSwitch,
	"Spinner": Spinner,
}

// Box specs that are about layout, and so are not copied to the control:
_layoutSpecs = "class parent left right center width top bottom middle height".split

// Load a layout file, and add its boxes to a new root box.  (The bounds of that
// must still be set.)
LoadLayout = function(path)
	lay = new layout.Layout
	lay.init
	lay.newBox "root"
	lay.addFromData grfon.parse(file_readAll(path))
	return lay
end function

// Create a control for each box in the given layout that has a "class".
// This may be a standard control, or one in extraClasses (a map of
// name:class).  All specs not related to layout (text, color, etc.) are
// copied to the control.  Returns a list of controls, in drawing order.
// After resolving the layout, call moveToBox on each one.
MakeControls = function(layout, extraClasses=null)
	result = []
	for box in layout.boxes
		if not box.specs.hasIndex("class") then continue
		className = box.specs["class"]
		if extraClasses and extraClasses.hasIndex(className) then
			ctlClass = extraClasses[className]
		else
			qa.assert controlClasses.hasIndex(className),
			  "unknown control class " + className + " in " + box.fullName
			ctlClass = controlClasses[className]
		end if
		ctl = ctlClass.Make(box.fullName)
		ctl.box = box
		for kv in box.specs
			if _layoutSpecs.indexOf(kv.key) == null then ctl[kv.key] = kv.value
		end for
		result.push ctl
	end for
	return result
end function

test = function
	rl.SetWindowTitle "Alchemy UI Test"

	dpiScale = rl.GetWindowScaleDPI
	print "DPI scale: " + dpiScale

	resPath = "assets/subdark/resources.grfon"
	rawData = file_readAll(resPath)
	if not rawData then
		print "Unable to read: " + resPath
		exit
	end if
	resData = grfon.parse(rawData)
	context = RenderContext.MakeFromResData(resData, "assets/subdark")

	// For testing purposes, let's draw the background over the whole window,
	// and then a single button, all at proper logical size.
	atlasTex = rl.LoadTexture("assets/subdark/" + resData.atlas)
	backgroundSrc = context.sourceFrames.DialogBG

	btn = PushButton.Make("HelloBtn", Rect.MakeXYWH(480-50, 500, 100, 32))
	btn.caption = "Hello!"
	btn.onClick = function
		responses = ["Nice click.", "Stop that!", "Don't press that button.",
		  "Hi.", "Hello yourself.", "Hi there!", "Clickity click.", "Don't push it."]
		label.text = responses[rnd * responses.len]
	end function
	
	spinner = Spinner.Make("Spinner", Rect.MakeXYWH(btn.maxX + 20, btn.y, 32, 32))

	label = StaticText.Make("Label1", Rect.MakeXYMaxXMaxY(
		btn.x, btn.y - 50, spinner.maxX, btn.y - 10))
	label.text = "This is a label."

	controls = [btn, spinner, label]
	
	bgDestR = Rect.MakeXYWH(0, 0, 800, 600)
	captionFont = context.fonts.System

	while not rl.WindowShouldClose
		yield
		//rl.SetWindowTitle rl.GetMouseX + ", " + rl.GetMouseY

		curScale = rl.GetWindowScaleDPI
		if curScale != dpiScale then
			print "DPI scale changed to: " + curScale
			dpiScale = curScale
		end if

		rl.BeginDrawing
		rl.ClearBackground rl.BLACK

		backgroundSrc.render context.root
		for ctl in controls
			ctl.render context
		end for

		if rl.IsMouseButtonPressed then
			mouse = {"x":rl.GetMouseX, "y":rl.GetMouseY}
			bestCtl = null
			bestScore = 0
			for ctl in controls
				score = ctl.canCaptureMouse(context, mouse)
				if score > bestScore then
					bestScore = score
					bestCtl = ctl
				end if
			end for
			if bestCtl then
				print "Capturing mouse: " + bestCtl.name
				bestCtl.captureMouse
			end if			
		end if
		
		rl.EndDrawing
	end while
end function

if locals == globals then test
