// FileDialog: lets the user browse the disk, and choose a file to open or save.
// (The design is based on the disk dialogs in Mini Micro 2.)
//
// Example:
//	dialog = fileDialog.FileDialog.Make(context, "Open Picture", "open", ["png", "jpg"])
//	dialog.onOK = function
//		openPicture dialog.path
//	end function
//	dialog.open context
//
// Its layout is fileDialog.grfon, in the theme folder.

import "importUtil"
ensureImport ["alchemyUI", "keyMap", "mathUtil"]

rl = raylib

//----------------------------------------------------------------------
// Paths.  These always use "/" (which also works on Windows), and never end
// with one, except for a root: "/", or a Windows drive like "C:/".

_isRoot = function(path)
	return path == "/" or (path.len == 3 and path[1:] == ":/")
end function

_join = function(folder, name)
	if folder[-1] == "/" then return folder + name
	return folder + "/" + name
end function

_nameOf = function(path)
	if _isRoot(path) then return path
	return path.split("/")[-1]
end function

_parentOf = function(path)
	if _isRoot(path) then return path
	result = path[:path.len - _nameOf(path).len]
	if not _isRoot(result) then result = result[:-1]
	return result
end function

// Get the full path of something that exists, or null if it doesn't.
_fullPath = function(path)
	info = file.info(path)
	if not info isa map then return null
	path = info.path.replace("\", "/")
	if path.len > 1 and path[-1] == "/" and not _isRoot(path) then path = path[:-1]
	return path
end function

_isFolder = function(path)
	info = file.info(path)
	return info isa map and info.isDirectory
end function

_extensionOf = function(name)
	parts = name.split(".")
	if parts.len < 2 then return ""
	return parts[-1].lower
end function

_homeFolder = function
	for key in ["HOME", "USERPROFILE"]
		if env.hasIndex(key) and _isFolder(env[key]) then return _fullPath(env[key])
	end for
	return null
end function

_sizeText = function(bytes)
	if bytes < 1024 then return bytes + " B"
	for unit in ["KB", "MB"]
		bytes = bytes / 1024
		if bytes < 1024 then return round(bytes, bytes < 10) + " " + unit
	end for
	return round(bytes / 1024, 1) + " GB"
end function

//----------------------------------------------------------------------
// PlacesList: folders to jump to, at the left side of the dialog.  Each item is a
// map with a name and path.
PlacesList = new alchemyUI.ListBox
PlacesList.name = "PlacesList"
PlacesList.rowHeight = 28

PlacesList.drawItem = function(context, item, r)
	font = context.fonts[self.font]
	alchemyUI.drawIcon "folder", r.x + 17, r.centerY, context.colors.weakText
	font.print font.shorten(item.name, r.width - 38), r.x + 32,
	  round(r.centerY - font.defaultSize/2), null, context.colors.text
end function

// Get the usual places for this computer.
standardPlaces = function
	result = []
	home = _homeFolder
	if home != null then
		result.push {"name": "Home", "path": home}
		for name in ["Desktop", "Documents", "Downloads"]
			path = _join(home, name)
			if _isFolder(path) then result.push {"name": name, "path": path}
		end for
	end if
	if version.platform[:3] == "Win" then
		for code in range("C".code, "Z".code)
			path = char(code) + ":/"
			if _isFolder(path) then result.push {"name": path[:2], "path": path}
		end for
	else
		result.push {"name": "Computer", "path": "/"}
	end if
	return result
end function

//----------------------------------------------------------------------
// FileList: the contents of a folder.  Each item is a map; see ReadFolder.
FileList = new alchemyUI.ListBox
FileList.name = "FileList"
FileList.sizeWidth = 70   // widths of the columns on the right
FileList.dateWidth = 90

// Get the contents of a folder, as items for a FileList; or null if we can't read
// it.  Files can be chosen only if they have one of the given extensions.
FileList.ReadFolder = function(path, extensions)
	names = file.children(path)
	if not names isa list then return null
	result = []
	for name in names
		if name[0] == "." then continue  // (hidden)
		itemPath = _join(path, name)
		info = file.info(itemPath)
		if not info isa map then continue  // (such as a broken link)
		item = {"name": name, "path": itemPath, "isFolder": info.isDirectory, "sortKey": name.lower}
		item.canChoose = item.isFolder or extensions.indexOf(_extensionOf(name)) != null
		item.sizeText = ""
		item.dateText = info.date[:10]
		if not item.isFolder then item.sizeText = _sizeText(info.size)
		result.push item
	end for
	result.sort "sortKey"
	return result
end function

FileList.canSelect = function(item)
	return item.canChoose
end function

FileList.drawItem = function(context, item, r)
	font = context.fonts[self.font]
	color = context.colors.text
	weakColor = context.colors.weakText
	if not item.canChoose then
		color = context.colors.disabledText
		weakColor = color
	end if
	icon = "document"
	if item.isFolder then icon = "folder"
	alchemyUI.drawIcon icon, r.x + 15, r.centerY, weakColor
	// Remember the shortened name, since that takes some time to work out.
	sizeX = r.maxX - self.dateWidth - self.sizeWidth
	nameWidth = sizeX - r.x - 28 - 6
	if item.get("shownWidth") != nameWidth then
		item.shownName = font.shorten(item.name, nameWidth)
		item.shownWidth = nameWidth
	end if
	y = round(r.centerY - font.defaultSize/2)
	font.print item.shownName, r.x + 28, y, null, color
	font.print item.sizeText, sizeX, y, null, weakColor
	font.print item.dateText, r.maxX - self.dateWidth, y, null, weakColor
end function

// FileHeader: the column headings above a FileList.
FileHeader = new alchemyUI.Panel
FileHeader.name = "FileHeader"
FileHeader.color = "panelHeader"
FileHeader.borderColor = "fieldBorder"
FileHeader.font = "SmallSystem"
FileHeader.list = null   // the FileList that we're for

FileHeader.render = function(context)
	super.render context
	r = self.list.relativeTo(context.root)
	font = context.fonts[self.font]
	y = round(self.relativeTo(context.root).centerY - font.defaultSize/2)
	dateX = r.maxX - self.list.dateWidth
	font.print "Name", r.x + 8, y, null, context.colors.weakText
	font.print "Size", dateX - self.list.sizeWidth, y, null, context.colors.weakText
	font.print "Modified", dateX, y, null, context.colors.weakText
end function

//----------------------------------------------------------------------
FileDialog = new alchemyUI.Dialog
FileDialog.name = "FileDialog"
FileDialog.resizable = true
FileDialog.path = null        // the full path the user chose; use this in onOK
FileDialog.saving = false
FileDialog.extensions = null  // which kinds of files can be chosen (lowercase)
FileDialog.folder = null      // full path of the folder we're showing
// Where to start; every FileDialog shares this, so it's where the last one was.
FileDialog.lastFolder = null
// Any more places the app wants to offer, as maps with a name and path.
FileDialog.extraPlaces = []

// Make a dialog.  kind is "open" or "save".  extensions is a list of file name
// extensions, without the "."; when saving, the first is added to the name if
// it doesn't have one of these.
FileDialog.Make = function(context, title, kind, extensions)
	lay = alchemyUI.LoadLayout(file.child(context.dirPath, "fileDialog.grfon"))
	dialog = super.Make(title, lay,
	  {"PlacesList": PlacesList, "FileList": FileList, "FileHeader": FileHeader})
	dialog.saving = kind == "save"
	dialog.extensions = extensions
	dialog.pathField = dialog.control("PathField")
	dialog.nameField = dialog.control("NameField")
	dialog.files = dialog.control("Files")
	dialog.places = dialog.control("Places")
	dialog.control("FileHeader").list = dialog.files
	dialog.files.scrollBar = dialog.control("FileScroll")

	// Leaving the path field, without pressing Enter, puts it back as it was.
	dialog.pathField.onDone = function
		dialog._showPath
	end function
	dialog.nameField.onChange = function
		dialog.files.selected = null  // (now it's the name that counts)
	end function
	dialog.files.onSelect = function
		item = dialog.files.selectedItem
		if dialog.saving and item != null and not item.isFolder then dialog.setName item.name
	end function
	dialog.files.onOpen = function
		dialog.finish true
	end function
	dialog.places.items = standardPlaces + self.extraPlaces
	dialog.places.onSelect = function
		place = dialog.places.selectedItem
		if place != null then dialog.setFolder place.path
		dialog._updatePlaces
	end function

	up = dialog.control("UpButton")
	up.enabled = function
		return not dialog.atRoot
	end function
	up.onClick = function
		dialog.goUp
	end function
	ok = dialog.control("okBtn")
	ok.enabled = function
		return dialog.canFinish
	end function
	ok.caption = function
		if dialog.saving and not dialog._folderSelected then return "Save"
		return "Open"
	end function

	if not dialog.saving then
		for ctl in [dialog.control("NameLabel"), dialog.nameField]
			dialog.controls.remove dialog.controls.indexOf(ctl)
		end for
	end if
	return dialog
end function

FileDialog.open = function(context)
	super.open context
	for path in [self.lastFolder, _homeFolder, "/", "C:/"]
		if path != null and self._tryFolder(path) then break
	end for
	if self.saving then context.setFocus self.nameField
end function

// Set the name to save as, and select it (except for the extension).
FileDialog.setName = function(name)
	self.nameField.setText name
	self.nameField.anchor = 0
	self.nameField.cursor = name.len
	extension = _extensionOf(name)
	if self.extensions.indexOf(extension) != null then
		self.nameField.cursor -= extension.len + 1
	end if
end function

// Show the given folder, if we can.  Returns whether that worked.
FileDialog._tryFolder = function(path)
	path = _fullPath(path)
	if path == null then return false
	items = FileList.ReadFolder(path, self.extensions)
	if items == null then return false
	self.folder = path
	FileDialog.lastFolder = path
	self.files.setItems items
	self._showPath
	self._updatePlaces
	return true
end function

// Show the given folder, optionally with something in it selected.  If we can't,
// tell the user, and stay where we are.
FileDialog.setFolder = function(path, selectName=null)
	if not self._tryFolder(path) then
		self._showAlert "Unable to open the folder """ + _nameOf(path) + """.",
		  "You may not have permission to see what is in it."
		return
	end if
	for i in self.files.items.indexes
		item = self.files.items[i]
		if item.name == selectName and item.canChoose then self.files.select i
	end for
end function

// Find whether we're showing a folder that isn't inside any other.
FileDialog.atRoot = function
	return _isRoot(self.folder)
end function

FileDialog.goUp = function
	if self.atRoot then return
	self.setFolder _parentOf(self.folder), _nameOf(self.folder)
end function

FileDialog._showPath = function
	self.pathField.setText self.folder
end function

// Highlight the current folder in the list of places, if it's there.
FileDialog._updatePlaces = function
	self.places.selected = null
	for i in self.places.items.indexes
		if self.places.items[i].path == self.folder then
			self.places.selected = i
			break
		end if
	end for
end function

// Go to a path that the user typed: either a folder, or a file to select.  It may
// be relative to the current folder, or (with "~") to the home folder.
FileDialog._goToTyped = function(path)
	path = path.replace("\", "/")
	if path == "" then return
	home = _homeFolder
	if home != null and (path == "~" or path[:2] == "~/") then path = home + path[1:]
	if path.len == 2 and path[1] == ":" then path += "/"
	if path[0] != "/" and path[1:3] != ":/" then path = _join(self.folder, path)
	full = _fullPath(path)
	if full == null then
		self._showAlert "Unable to find """ + _nameOf(path) + """.", "Check the path, and try again."
	else if _isFolder(full) then
		self.setFolder full
	else
		self.setFolder _parentOf(full), _nameOf(full)
	end if
end function

FileDialog._folderSelected = function
	item = self.files.selectedItem
	return item != null and item.isFolder
end function

// Get the name to save as, with an extension; or null if what's typed isn't valid.
FileDialog._nameToSave = function
	name = self.nameField.text
	while name and name[0] == " "
		name = name[1:]
	end while
	while name and name[-1] == " "
		name = name[:-1]
	end while
	if name == "" or name == "." or name == ".." then return null
	for c in "/\:"
		if name.indexOf(c) != null then return null
	end for
	if self.extensions.indexOf(_extensionOf(name)) == null then name += "." + self.extensions[0]
	return name
end function

// Find whether the OK button has something to act on.
FileDialog.canFinish = function
	if self.files.selected != null then return true
	return self.saving and self._nameToSave != null
end function

// Do what the OK or Cancel button does.  OK with a folder selected just opens that
// folder; otherwise it's done, once the user agrees to replace any existing file.
FileDialog.finish = function(ok)
	if not ok then
		super.finish false
		return
	end if
	if not self.canFinish then return
	if self._folderSelected then
		self.setFolder self.files.selectedItem.path
		return
	end if
	if not self.saving then
		self.path = self.files.selectedItem.path
		super.finish true
		return
	end if

	name = self._nameToSave
	self.path = _join(self.folder, name)
	if not file.exists(self.path) then
		super.finish true
	else if _isFolder(self.path) then
		self._showAlert "There is already a folder named """ + self._shorten(name) + """.",
		  "Choose a different name."
	else
		self._askToReplace name
	end if
end function

FileDialog._askToReplace = function(name)
	dialog = self
	alert = alchemyUI.Alert.Make(self._context,
	  """" + self._shorten(name) + """ already exists. Do you want to replace it?",
	  "Replacing it will overwrite what is in it now.", {"ok": "Replace", "cancel": "Cancel"})
	alert.onOK = function
		dialog._close
		dialog.onOK
	end function
	alert.onCancel = function
		dialog._context.setFocus dialog.nameField
	end function
	alert.open self._context
end function

FileDialog._showAlert = function(message, details)
	dialog = self
	alert = alchemyUI.Alert.Make(self._context, message, details)
	alert.onOK = function
		if dialog.saving then dialog._context.setFocus dialog.nameField
	end function
	alert.onCancel = @alert.onOK
	alert.open self._context
end function

// Shorten a file name, for use in an alert.
FileDialog._shorten = function(name)
	return self._context.fonts.System.shorten(name, 260)
end function

FileDialog.track = function(context, mouse)
	super.track context, mouse
	wheel = rl.GetMouseWheelMoveV.y
	scrollBar = self.files.scrollBar
	overFiles = self.files.relativeTo(context.root).contains(mouse) or
	  scrollBar.relativeTo(context.root).contains(mouse)
	if wheel != 0 and overFiles then
		scrollBar.scrollTo scrollBar.scroll - wheel * self.files.rowHeight * 3
	end if
end function

FileDialog.handleKeys = function(context)
	inPath = refEquals(context.focus, self.pathField)
	direction = keyMap.keyTyped(rl.KEY_DOWN) - keyMap.keyTyped(rl.KEY_UP)
	if direction != 0 and keyMap.commandDown then
		if direction < 0 then
			self.goUp
		else if self._folderSelected then
			self.finish true
		end if
	else if direction != 0 then
		self.files.moveSelection direction
	else if rl.IsKeyPressed(rl.KEY_TAB) then
		if not inPath then
			context.setFocus self.pathField
			self.pathField.doCommand "selectAll"
		else
			self._leavePath context
		end if
	else if inPath and rl.IsKeyPressed(rl.KEY_ESCAPE) then
		self._leavePath context
	else if inPath and (rl.IsKeyPressed(rl.KEY_ENTER) or rl.IsKeyPressed(rl.KEY_KP_ENTER)) then
		path = self.pathField.text
		self._leavePath context
		self._goToTyped path
	else
		super.handleKeys context
	end if
end function

FileDialog._leavePath = function(context)
	if self.saving then context.setFocus self.nameField else context.setFocus null
end function
