// Key map: converts between raylib key codes and the characters those keys
// type in the user's keyboard layout.  (Based on key.ms in Soda.)
//
// Raylib's KEY_* constants are really about position: KEY_Z means "the key where
// Z is on a US QWERTY keyboard", which under Dvorak types a semicolon.  So for
// anything named by its character, like the Z in control-Z, use this instead.
// Keys that don't type a character (arrows, Delete, etc.) need no conversion.

import "importUtil"
ensureImport "mapUtil"

rl = raylib

// All the keys that depend on the layout.  Their codes happen to be the ASCII
// values of the (uppercase) characters they type in QWERTY.
_layoutKeys = range(rl.KEY_A, rl.KEY_Z) + range(rl.KEY_ZERO, rl.KEY_NINE) +
  [rl.KEY_APOSTROPHE, rl.KEY_COMMA, rl.KEY_MINUS, rl.KEY_PERIOD, rl.KEY_SLASH,
  rl.KEY_SEMICOLON, rl.KEY_EQUAL, rl.KEY_LEFT_BRACKET, rl.KEY_BACKSLASH,
  rl.KEY_RIGHT_BRACKET, rl.KEY_GRAVE]

_codeToChar = {}
_charToCode = {}

// Read the current keyboard layout.  Requires the window to exist.  Call this
// again whenever the user might have switched layouts.
refresh = function
	outer._codeToChar = {}
	outer._charToCode = {}
	ready = rl.IsWindowReady
	for code in _layoutKeys
		c = ""
		if ready then c = rl.GetKeyName(code).lower
		if c == "" then c = char(code).lower  // (unknown; assume QWERTY)
		_codeToChar[code] = c
		if not _charToCode.hasIndex(c) then _charToCode[c] = code
	end for
	// If the layout has no key for some character (as with Z in a Cyrillic
	// layout), fall back on its QWERTY position.
	for code in _layoutKeys
		c = char(code).lower
		if not _charToCode.hasIndex(c) then _charToCode[c] = code
	end for
end function

// Get the character typed by the key with the given code (without Shift, and
// lowercase); or null if that key isn't one that depends on the layout.
charForCode = function(code)
	return _codeToChar.get(code)
end function

// Get the code of the key that types the given character, or null if none.
codeForChar = function(c)
	return _charToCode.get(c.lower)
end function

// Find whether the key for the given character was just pressed, or is
// repeating because it's held down.
typed = function(c)
	code = codeForChar(c)
	if code == null then return false
	return keyTyped(code)
end function

// Same, but given a raylib key code.  (Use this only for keys that don't depend
// on the layout.)
keyTyped = function(code)
	return rl.IsKeyPressed(code) or rl.IsKeyPressedRepeat(code)
end function

// Find whether the user is holding the modifier key for shortcuts like Undo:
// either Control, or (as is usual on a Mac) Command.
commandDown = function
	return rl.IsKeyDown(rl.KEY_LEFT_CONTROL) or rl.IsKeyDown(rl.KEY_RIGHT_CONTROL) or
	  rl.IsKeyDown(rl.KEY_LEFT_SUPER) or rl.IsKeyDown(rl.KEY_RIGHT_SUPER)
end function

shiftDown = function
	return rl.IsKeyDown(rl.KEY_LEFT_SHIFT) or rl.IsKeyDown(rl.KEY_RIGHT_SHIFT)
end function

altDown = function
	return rl.IsKeyDown(rl.KEY_LEFT_ALT) or rl.IsKeyDown(rl.KEY_RIGHT_ALT)
end function

refresh
