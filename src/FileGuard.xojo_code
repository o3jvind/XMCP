#tag Module
Protected Module FileGuard
	#tag Method, Flags = &h0
		Sub Configure(enabled As Boolean, rootsCSV As String)
		  // Called once at startup from App.Configure.
		  // Parses the --file-root option (comma-separated absolute paths) into
		  // a canonicalised allowlist. If enabled with no roots given, defaults
		  // to /tmp - on Windows to the user's temporary folder - so script
		  // deployment works out of the box.
		  //
		  // An entry that isn't an absolute path for this platform (a relative
		  // path, a typo, or a macOS path such as /tmp on Windows) can't be
		  // allowed; it is kept in IgnoredRootsDescription so the startup log
		  // and every access-denied message can say why it has no effect,
		  // rather than leaving the user to guess.
		  
		  mEnabled = enabled
		  mRoots.RemoveAll
		  mIgnoredRoots.RemoveAll
		  
		  If Not enabled Then Return
		  
		  Var cleaned As String = rootsCSV.Trim
		  If cleaned = "" Then
		    #If TargetWindows Then
		      cleaned = SpecialFolder.Temporary.NativePath
		    #Else
		      cleaned = "/tmp"
		    #EndIf
		  End If
		  
		  Var parts() As String = cleaned.Split(",")
		  For Each p As String In parts
		    Var candidate As String = p.Trim
		    If candidate = "" Then Continue
		    Var norm As String = NormalizePath(candidate)
		    If norm <> "" Then
		      // Resolve the root itself: a root that is a symlink would otherwise
		      // never match the resolved paths it is compared against.
		      mRoots.Add(NormalizePath(ResolvedOrLexical(norm)))
		    Else
		      mIgnoredRoots.Add(candidate)
		    End If
		  Next p
		  
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Function Enabled() As Boolean
		  // True when the file tools were enabled via --enable-file-tools.
		  Return mEnabled
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function AllowedRootsDescription() As String
		  // Human-readable list of the allowed roots, for error messages and logging.
		  Return String.FromArray(mRoots, ", ")
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function IgnoredRootsDescription() As String
		  // The --file-root entries that were dropped because they aren't absolute
		  // paths on this platform, for the startup warning and error messages.
		  Return String.FromArray(mIgnoredRoots, ", ")
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function NormalizePath(path As String) As String
		  // Lexically canonicalise an absolute path. On Windows see
		  // NormalizeWindowsPath; elsewhere an absolute POSIX path:
		  //   - requires a leading "/" (returns "" for relative or empty paths)
		  //   - resolves "." and ".." segments (".." above root stays at root)
		  //   - collapses duplicate slashes
		  //   - maps the standard macOS symlinked prefixes /tmp, /var and /etc
		  //     to their /private equivalents so comparisons are consistent
		  //
		  // Lexical only by design -- callers pair this with ResolvedOrLexical,
		  // which resolves symlinks, and re-normalise the result.
		  
		  #If TargetWindows Then
		    Return NormalizeWindowsPath(path)
		  #EndIf

		  Var t As String = path.Trim
		  Var firstChar As String = t.Left(1)
		  If firstChar <> "/" Then Return ""
		  
		  Var segs() As String = t.Split("/")
		  Var stack() As String
		  
		  For Each seg As String In segs
		    If seg = "" Or seg = "." Then Continue
		    If seg = ".." Then
		      If stack.Count > 0 Then
		        stack.RemoveAt(stack.LastIndex)
		      End If
		      Continue
		    End If
		    stack.Add(seg)
		  Next seg
		  
		  Var joined As String = String.FromArray(stack, "/")
		  Var result As String = "/" + joined
		  
		  // Map macOS symlinked system prefixes to their real /private locations.
		  Var head5 As String = result.Left(5)
		  If result = "/tmp" Or head5 = "/tmp/" Then
		    result = "/private" + result
		  ElseIf result = "/var" Or head5 = "/var/" Then
		    result = "/private" + result
		  ElseIf result = "/etc" Or head5 = "/etc/" Then
		    result = "/private" + result
		  End If
		  
		  Return result
		  
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function Validate(path As String, ByRef reason As String) As Boolean
		  // Returns True when the given path is inside one of the allowed roots.
		  // On failure, reason is set to a message suitable for a ToolResult.
		  
		  If Not mEnabled Then
		    reason = "File tools are disabled. Start XMCP with --enable-file-tools to enable them."
		    Return False
		  End If
		  
		  Var norm As String = NormalizePath(path)
		  If norm = "" Then
		    #If TargetWindows Then
		      reason = "Path must be absolute, with a drive letter (C:\...) or as a network path (\\server\share\...): " + path
		    #Else
		      reason = "Path must be absolute: " + path
		    #EndIf
		    Return False
		  End If

		  // Resolve symlinks (and on Windows junctions) before comparing.
		  // Lexical normalisation alone lets a link inside an allowed root point
		  // anywhere on the disk.
		  norm = NormalizePath(ResolvedOrLexical(norm))
		  
		  Var sep As String = Separator
		  For Each root As String In mRoots
		    // Windows compares paths without regard to case, and Xojo's "="
		    // on strings ignores case too.
		    If norm = root Then Return True
		    
		    // A root that already ends in the separator is a drive or the
		    // filesystem root itself ("C:\", "/").
		    Var prefix As String = root + sep
		    If root.EndsWith(sep) Then
		      prefix = root
		    End If
		    
		    Var prefixLen As Integer = prefix.Length
		    Var head As String = norm.Left(prefixLen)
		    If head = prefix Then Return True
		  Next root
		  
		  Var rootsList As String = String.FromArray(mRoots, ", ")
		  If mRoots.Count = 0 Then
		    reason = "Access denied: no --file-root folder can be used, so no path is allowed."
		  Else
		    reason = "Access denied: '" + path + "' is outside the allowed file roots (" + rootsList + "). Adjust with --file-root."
		  End If
		  If mIgnoredRoots.Count > 0 Then
		    reason = reason + " Ignored --file-root entries, because they aren't absolute paths on this platform: " + String.FromArray(mIgnoredRoots, ", ") + "."
		  End If
		  Return False
		  
		End Function
	#tag EndMethod


	#tag Method, Flags = &h21
		Private Function DecodeUTF16(buffer As MemoryBlock, charCount As Integer) As String
		  // A Windows API's UTF-16 answer as a UTF-8 string.
		  Return buffer.StringValue(0, charCount * 2).DefineEncoding(Encodings.UTF16).ConvertEncoding(Encodings.UTF8)
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function IsDriveAbsolute(path As String) As Boolean
		  // "C:\..." - a drive letter, a colon and a backslash. "C:foo" is
		  // relative to that drive's current folder, so it doesn't count.
		  If path.Length < 3 Then Return False
		  If path.Middle(1, 2) <> ":\" Then Return False
		  // IndexOf ignores case, so this accepts "c:\" as well as "C:\".
		  Var driveLetters As String = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
		  Return driveLetters.IndexOf(path.Left(1)) >= 0
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function IsUNCPath(path As String) As Boolean
		  // "\\server\share..." with both a server and a share name. The device
		  // namespaces "\\?\" and "\\.\" are not accepted: they bypass the
		  // normalisation the rest of Windows applies, so the same file can be
		  // named in ways the comparison here would not recognise.
		  If Not path.BeginsWith("\\") Then Return False
		  If path.BeginsWith("\\?\") Or path.BeginsWith("\\.\") Then Return False

		  Var parts() As String = path.Middle(2).Split("\")
		  If parts.Count < 2 Then Return False
		  Return parts(0) <> "" And parts(1) <> ""
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function NormalizeWindowsPath(path As String) As String
		  // Canonicalise an absolute Windows path: "C:\..." or "\\server\share\...",
		  // with "/" accepted as a separator. Returns "" for anything else -
		  // relative paths, "C:foo", "\foo" without a drive, the "\\?\" and
		  // "\\.\" device namespaces, and a device name such as CON where Windows
		  // still maps it to one (see below).
		  //
		  // The path is normalised by GetFullPathNameW, the same routine Windows
		  // applies when a file is opened, so "." and "..", duplicate
		  // separators and the trailing dots and spaces Windows ignores are
		  // handled exactly as when the file tools then open the path, rather
		  // than by a reimplementation that could disagree with it.

		  Var t As String = path.Trim.ReplaceAll("/", "\")
		  If Not IsDriveAbsolute(t) And Not IsUNCPath(t) Then Return ""

		  Var full As String = WindowsFullPath(t)
		  // Where Windows still treats a name such as CON as a device, it comes
		  // back in the "\\.\" namespace and is refused here. (Windows 11 no
		  // longer does that for a name inside a full path; it is then just a
		  // file name like any other.)
		  If Not IsDriveAbsolute(full) And Not IsUNCPath(full) Then Return ""

		  If IsDriveAbsolute(full) Then
		    full = full.Left(1).Uppercase + full.Middle(1)
		  End If

		  // No trailing separator, except on a drive root ("C:\").
		  While full.EndsWith("\") And Not (full.Length = 3 And IsDriveAbsolute(full))
		    full = full.Left(full.Length - 1)
		  Wend

		  Return full
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function RealPath(path As String) As String
		  // Resolves symlinks via realpath(3) on macOS, and symlinks and
		  // junctions via GetFinalPathNameByHandleW on Windows. Returns "" when
		  // the path does not exist, or on platforms without either call,
		  // leaving the caller on the lexical result.

		  #If TargetMacOS Then
		    Declare Function realpath Lib "/usr/lib/libSystem.dylib" (path As CString, resolved As Ptr) As Ptr

		    Var buffer As New MemoryBlock(4096)
		    Var answer As Ptr = realpath(path, buffer)
		    If answer = Nil Then
		      Return ""
		    End If

		    Return buffer.CString(0)
		  #ElseIf TargetWindows Then
		    // Opening with no access rights is enough to ask for the final path,
		    // and FILE_FLAG_BACKUP_SEMANTICS lets a folder be opened too. Without
		    // FILE_FLAG_OPEN_REPARSE_POINT the open follows every symlink and
		    // junction, so the answer is where the path really leads.
		    Declare Function CreateFileW Lib "kernel32.dll" (fileName As WString, access As UInt32, shareMode As UInt32, security As Ptr, disposition As UInt32, flags As UInt32, template As Integer) As Integer
		    Declare Function GetFinalPathNameByHandleW Lib "kernel32.dll" (handle As Integer, buffer As Ptr, bufferLength As UInt32, flags As UInt32) As UInt32
		    Declare Function CloseHandle Lib "kernel32.dll" (handle As Integer) As Int32

		    Const kShareReadWriteDelete = 7
		    Const kOpenExisting = 3
		    Const kBackupSemantics = &h02000000
		    Const kInvalidHandle = -1
		    Const kMaxChars = 32768

		    Var handle As Integer = CreateFileW(path, 0, kShareReadWriteDelete, Nil, kOpenExisting, kBackupSemantics, 0)
		    If handle = kInvalidHandle Or handle = 0 Then
		      Return ""
		    End If

		    Var buffer As New MemoryBlock(kMaxChars * 2)
		    // Flags 0: the normalised name, with a drive letter where there is one.
		    Var count As UInt32 = GetFinalPathNameByHandleW(handle, buffer, kMaxChars, 0)
		    Call CloseHandle(handle)
		    If count = 0 Or count >= kMaxChars Then
		      Return ""
		    End If

		    // The answer is in the "\\?\" namespace: "\\?\C:\..." for a drive,
		    // "\\?\UNC\server\share\..." for a network path.
		    Var result As String = DecodeUTF16(buffer, count)
		    If result.BeginsWith("\\?\UNC\") Then
		      result = "\\" + result.Middle(8)
		    ElseIf result.BeginsWith("\\?\") Then
		      result = result.Middle(4)
		    End If
		    Return result
		  #Else
		    #Pragma Unused path
		    Return ""
		  #EndIf

		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function ResolvedOrLexical(path As String) As String
		  // Symlink-resolved form of an already lexically normalised path.
		  // A file that does not exist yet cannot be resolved directly, so the
		  // parent is resolved instead and the name reattached -- which is exactly
		  // the case that matters when creating a file. Falls back to the input.

		  Var direct As String = RealPath(path)
		  If direct <> "" Then
		    Return direct
		  End If

		  Var sep As String = Separator
		  Var segs() As String = path.Split(sep)
		  If segs.Count < 2 Then
		    Return path
		  End If

		  Var baseName As String = segs(segs.LastIndex)
		  segs.RemoveAt(segs.LastIndex)

		  Var parent As String = String.FromArray(segs, sep)
		  If parent = "" Then
		    parent = "/"
		  ElseIf TargetWindows And parent.EndsWith(":") Then
		    // The parent of "C:\name" is the drive root, "C:\" - not "C:", which
		    // means the current folder on that drive.
		    parent = parent + "\"
		  End If

		  Var realParent As String = RealPath(parent)
		  If realParent = "" Then
		    Return path
		  End If

		  If realParent.EndsWith(sep) Then
		    Return realParent + baseName
		  End If

		  Return realParent + sep + baseName

		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function Separator() As String
		  // The path separator NormalizePath produces on this platform.
		  #If TargetWindows Then
		    Return "\"
		  #Else
		    Return "/"
		  #EndIf
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function WindowsFullPath(path As String) As String
		  // GetFullPathNameW's normalised form of path, or "" if it fails.
		  #If TargetWindows Then
		    Declare Function GetFullPathNameW Lib "kernel32.dll" (fileName As WString, bufferLength As UInt32, buffer As Ptr, filePart As Ptr) As UInt32

		    Const kMaxChars = 32768
		    Var buffer As New MemoryBlock(kMaxChars * 2)
		    Var count As UInt32 = GetFullPathNameW(path, kMaxChars, buffer, Nil)
		    If count = 0 Or count >= kMaxChars Then
		      Return ""
		    End If
		    Return DecodeUTF16(buffer, count)
		  #Else
		    #Pragma Unused path
		    Return ""
		  #EndIf
		End Function
	#tag EndMethod

	#tag Property, Flags = &h21
		Private mEnabled As Boolean
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mIgnoredRoots() As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mRoots() As String
	#tag EndProperty

	#tag Note, Name = DesignNotes
		FileGuard is the security policy for the write_file / read_file / hash_file tools.
		
		The file tools are DISABLED by default and only registered when the server is
		started with --enable-file-tools. When enabled, access is restricted to the
		directories listed in --file-root (comma-separated absolute paths, default /tmp,
		on Windows the user's temporary folder).
		
		Rationale: the other XMCP tools all go through the Xojo IDE, which forms a
		natural boundary. Direct filesystem access is a larger attack surface (prompt
		injection, confused deputy), so it is opt-in and sandboxed.
		
		macOS and Linux: canonicalisation is lexical (dot-segments, duplicate slashes,
		macOS /private prefix mapping) and is then resolved through realpath(3), so a
		symlink inside an allowed root cannot be used to write outside it. For a path
		that does not exist yet the parent is resolved and the name reattached.

		Windows: only drive paths (C:\...) and network paths (\\server\share\...) are
		accepted, with / allowed as a separator. They are normalised by
		GetFullPathNameW - the routine Windows itself applies when a file is opened -
		and then resolved through GetFinalPathNameByHandleW, which follows symlinks and
		junctions, with the same parent fallback. Paths are compared without regard to
		case, as Windows does. The \\?\ and \\.\ device namespaces are refused, and so
		is a device name (CON, NUL, ...) where Windows still maps it to a device;
		Windows 11 no longer does that inside a full path, where it is an ordinary
		file name.

		Residual risk: the check and the subsequent open are separate syscalls, so a
		symlink swapped in between the two would still escape. Xojo exposes no
		openat-style primitive, so this is narrowed rather than eliminated.
	#tag EndNote

	#tag ViewBehavior
		#tag ViewProperty
			Name="Name"
			Visible=true
			Group="ID"
			InitialValue=""
			Type="String"
			EditorType=""
		#tag EndViewProperty
	#tag EndViewBehavior
End Module
#tag EndModule
