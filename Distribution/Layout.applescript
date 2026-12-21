-- Target only the disk attached by package.command, even with other windows open.
on run argv
  set volumeRoot to POSIX file (item 1 of argv) as alias
  set artwork to POSIX file ((item 1 of argv) & "/.background/installer.tiff") as alias
  set configuring to item 2 of argv is "configure"
  tell application "Finder"
    set targetDisk to disk of volumeRoot
    open targetDisk
    delay 1
    tell targetDisk
      set w to container window
      if configuring then
        set current view of w to icon view
        set toolbar visible of w to false
        set statusbar visible of w to false
        set pathbar visible of w to false
        tell icon view options of w
          set arrangement to not arranged
          set icon size to 96
          set text size to 13
          set label position to bottom
          set shows item info to false
          set shows icon preview to true
          set background picture to artwork
        end tell
        set position of item "Hanasou!.app" to {164, 136}
        set position of item "Applications" to {436, 136}
        set position of item "Installation Guide.pdf" to {300, 258}
        -- Resizing during the toolbar transition can leave Finder's default width.
        delay 1
        set bounds of w to {220, 110, 820, 562}
        delay 1
      else
        set {x1, y1, x2, y2} to bounds of w
        if x2 - x1 is not 600 or y2 - y1 is not 452 then error "Incorrect installer window size"
        if toolbar visible of w or statusbar visible of w or pathbar visible of w then error "Unexpected Finder bars"
        if current view of w is not icon view then error "Expected icon view"
        if icon size of icon view options of w is not 96 then error "Incorrect icon size"
        if position of item "Hanasou!.app" is not {164, 136} then error "App moved"
        if position of item "Applications" is not {436, 136} then error "Applications moved"
        if position of item "Installation Guide.pdf" is not {300, 258} then error "Guide moved"
      end if
      close w
    end tell
  end tell
end run
