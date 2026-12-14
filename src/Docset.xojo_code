#tag Class
Protected Class Docset
	#tag Method, Flags = &h0
		Sub Constructor(bundlePath As FolderItem)
		  // Lazy DB attach, same pattern as SemanticSearch.EnsureDatabase: a
		  // docset bundle whose dsidx is briefly unreadable at startup should
		  // not crash the server — it's simply unavailable until re-probed.
		  mBundlePath = bundlePath
		  mName = bundlePath.Name
		  If mName.Right(7) = ".docset" Then mName = mName.Left(mName.Length - 7)

		  mDocumentsPath = bundlePath.Child("Contents").Child("Resources").Child("Documents")
		  mHasDatabase = False
		  mTarixExtractAttempted = False
		  Call EnsureDatabase
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function EnsureDatabase() As Boolean
		  If mHasDatabase Then Return True

		  Var dsidx As FolderItem = mBundlePath.Child("Contents").Child("Resources").Child("docSet.dsidx")
		  If dsidx = Nil Or Not dsidx.Exists Then Return False

		  mDB = New SQLiteDatabase
		  mDB.DatabaseFile = dsidx
		  Try
		    mDB.Connect
		  Catch e As DatabaseException
		    mDB = Nil
		    Return False
		  End Try

		  mHasDatabase = True
		  Return True
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function EnsureDocuments() As Boolean
		  // Most docsets ship Contents/Resources/Documents/ directly. Some
		  // (e.g. Dash's disk-space-saving distributions) instead ship the
		  // same tree packed into Contents/Resources/tarix.tgz, with no
		  // Documents/ folder on disk at all. For those, extract the archive
		  // once into a per-docset cache under Application Support and read
		  // from there afterward — Xojo's FolderItem.Unzip only understands
		  // the ZIP format, not tar+gzip, so this shells out to the system
		  // `tar` binary (same approach as GetSystemLog's `log show` call).
		  //
		  // On failure, mExtractError says why, so get_docset_entry can report
		  // it instead of a misleading "No entry named ...".
		  If mDocumentsPath <> Nil And mDocumentsPath.Exists Then Return True
		  If mTarixExtractAttempted Then Return mDocumentsPath <> Nil And mDocumentsPath.Exists

		  mTarixExtractAttempted = True

		  Var tarixFile As FolderItem = mBundlePath.Child("Contents").Child("Resources").Child("tarix.tgz")
		  If tarixFile = Nil Or Not tarixFile.Exists Then
		    mExtractError = "The docset has no Contents/Resources/Documents folder and no tarix.tgz archive."
		    Return False
		  End If

		  // FolderItem.Child returns Nil if any path component up to the
		  // immediate parent doesn't exist yet on disk — it does not create
		  // intermediate folders the way the FolderItem constructor does for
		  // a path string. So each level below ApplicationData must be
		  // resolved and created (if missing) before descending further.
		  Var destFolder As FolderItem = EnsureCacheFolder(mName)
		  If destFolder = Nil Then
		    mExtractError = "Could not create the docset cache folder dk.o3jvind.xmcp/docset-cache/" + mName + " in the application data folder."
		    Return False
		  End If

		  // An earlier run may already have extracted this archive. Reuse that
		  // extraction only if the marker written after a successful extraction
		  // matches the archive's current size and date, so a half-finished
		  // extraction (e.g. the process was stopped mid-way) or one from an
		  // older version of the docset is extracted again.
		  Const kExtractedMarker = ".xmcp-extracted"
		  Var stamp As String = tarixFile.Length.ToString + " " + tarixFile.ModificationDateTime.SQLDateTime
		  Var marker As FolderItem = destFolder.Child(kExtractedMarker)
		  If marker <> Nil And marker.Exists Then
		    Var saved As String
		    Try
		      Var mis As TextInputStream = TextInputStream.Open(marker)
		      saved = mis.ReadAll
		      mis.Close
		    Catch e As IOException
		      saved = ""
		    End Try

		    If saved.Trim = stamp Then
		      Var cached As FolderItem = FindDocumentsFolder(destFolder)
		      If cached <> Nil Then
		        mDocumentsPath = cached
		        Return True
		      End If
		    End If

		    // Stale or unreadable: remove it so a failed extraction below can't
		    // leave a matching marker next to incomplete files.
		    Try
		      marker.Remove
		    Catch e As IOException
		    End Try
		  End If

		  // Large docsets can be 50+ MB compressed; Xojo's own docset is 177 MB
		  // and took 85 s to extract on Windows 11, so allow generous headroom.
		  // Only the first read pays this: later runs reuse the extraction.
		  Const kTarTimeoutMS = 300000

		  Var sh As New Shell
		  sh.TimeOut = kTarTimeoutMS
		  #If TargetWindows Then
		    // Windows 10 (version 1803) and later ship bsdtar as System32\tar.exe,
		    // which reads .tgz. Shell runs commands through cmd.exe there, where
		    // /usr/bin/tar does not exist and single quotes are not quotes, so
		    // the paths go in double quotes (a Windows path cannot contain one).
		    //
		    // Two traps, both measured on Windows 11:
		    // - The tar.exe path stays unquoted. cmd.exe strips the first and
		    //   last quote of a command line that starts with a quote and has
		    //   more, which mangled the whole line - and Shell.Execute(command,
		    //   parameters) quotes the command itself, so it can't be used.
		    //   System32 has no spaces in its path.
		    // - A folder's NativePath ends in "\", and \" inside an argument
		    //   reads as an escaped quote, so the trailing "\" is dropped.
		    Var tarExe As FolderItem = SpecialFolder.System.Child("tar.exe")
		    If tarExe = Nil Or Not tarExe.Exists Then
		      mExtractError = "Cannot extract tarix.tgz: tar.exe was not found in the Windows System32 folder (it ships with Windows 10 version 1803 and later)."
		      Return False
		    End If
		    Var destPath As String = destFolder.NativePath
		    While destPath.Length > 3 And destPath.EndsWith("\")
		      destPath = destPath.Left(destPath.Length - 1)
		    Wend
		    sh.Execute(tarExe.NativePath + " -xzf """ + tarixFile.NativePath + """ -C """ + destPath + """")
		  #Else
		    sh.Execute("/usr/bin/tar -xzf " + EscapeShellArg(tarixFile.NativePath) + " -C " + EscapeShellArg(destFolder.NativePath))
		  #EndIf

		  If sh.ExitCode <> 0 Then
		    mExtractError = "Could not extract " + tarixFile.NativePath + " (tar exit code " + sh.ExitCode.ToString + ")"
		    Var output As String = sh.Result.Trim
		    If output <> "" Then mExtractError = mExtractError + ": " + output.Left(500)
		    Return False
		  End If

		  // The archive contains the whole bundle (e.g. "AppleScript.docset/
		  // Contents/Resources/Documents/..."), not just the Documents subtree,
		  // so locate Documents/ wherever it landed inside the extracted tree.
		  Var extractedDocuments As FolderItem = FindDocumentsFolder(destFolder)
		  If extractedDocuments = Nil Then
		    mExtractError = "Extracted " + tarixFile.NativePath + " but found no Documents folder in it."
		    Return False
		  End If

		  // Not fatal if this fails: the next start just extracts again.
		  Try
		    Var mos As TextOutputStream = TextOutputStream.Create(destFolder.Child(kExtractedMarker))
		    mos.Write(stamp)
		    mos.Close
		  Catch e As IOException
		  End Try

		  mDocumentsPath = extractedDocuments
		  Return True
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function EnsureCacheFolder(docsetName As String) As FolderItem
		  // Builds ~/Library/Application Support/dk.o3jvind.xmcp/docset-cache/<docsetName>/
		  // one level at a time, since FolderItem.Child returns Nil the moment
		  // any intermediate component is missing on disk.
		  Var appSupport As FolderItem = SpecialFolder.ApplicationData
		  If appSupport = Nil Or Not appSupport.Exists Then Return Nil

		  Var current As FolderItem = appSupport
		  For Each segment As String In Array("dk.o3jvind.xmcp", "docset-cache", docsetName)
		    Var next_ As FolderItem = current.Child(segment)
		    If next_ = Nil Then Return Nil

		    If Not next_.Exists Then
		      Try
		        next_.CreateFolder
		      Catch e As IOException
		        Return Nil
		      End Try
		    End If

		    current = next_
		  Next segment

		  Return current
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function EntryCount() As Integer
		  If Not EnsureDatabase Then Return 0

		  Try
		    Var rs As RowSet = mDB.SelectSQL("SELECT COUNT(*) AS n FROM searchIndex")
		    If rs = Nil Or Not rs.AfterLastRow = False Then Return 0
		    Return rs.Column("n").IntegerValue
		  Catch e As DatabaseException
		    Return 0
		  End Try
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function GetEntry(entryName As String) As String
		  // Returns "" if the entry, its HTML file, or the DB itself is
		  // unavailable — callers surface a ToolResult.Failure in that case.
		  // LastError then says why, or is "" when the entry simply doesn't
		  // exist. The name is looked up before the documents are made
		  // available, so an unknown name never triggers a tarix extraction.
		  mLastError = ""
		  If Not EnsureDatabase Then
		    mLastError = "Could not open the docset index (Contents/Resources/docSet.dsidx)."
		    Return ""
		  End If

		  // CAST(?1 AS TEXT): a String read from StdIn carries no encoding, and
		  // a String with no encoding can be bound as a BLOB. In SQLite a BLOB
		  // never equals a TEXT value, so "name = ?1" matched nothing even for
		  // names search_docset had just returned (its LIKE converts both
		  // sides to text, which is why searching worked). Measured against
		  // Zeal's Xojo docset: name = 'JSONItem.Append' finds 1 row, name =
		  // CAST('JSONItem.Append' AS BLOB) finds 0.
		  Var path As String
		  Try
		    Var rs As RowSet = mDB.SelectSQL("SELECT path FROM searchIndex WHERE name = CAST(?1 AS TEXT) LIMIT 1", entryName)
		    If rs = Nil Or rs.AfterLastRow Then Return ""
		    path = rs.Column("path").StringValue
		  Catch e As DatabaseException
		    mLastError = "The docset index query failed: " + e.Message
		    Return ""
		  End Try

		  If path = "" Then Return ""

		  If Not EnsureDocuments Then
		    mLastError = mExtractError
		    If mLastError = "" Then mLastError = "The docset's Documents folder is missing."
		    Return ""
		  End If

		  // path may carry a trailing #anchor fragment — only the file part
		  // identifies what to read from Documents/; the anchor names a
		  // location within that file, which plain-text output can't scroll
		  // to, so it's dropped after locating the file.
		  Var relativeFile As String = path
		  Var hashPos As Integer = path.IndexOf("#")
		  If hashPos >= 0 Then relativeFile = path.Left(hashPos)

		  Var htmlFile As FolderItem = ResolveDocumentPath(relativeFile)
		  If htmlFile = Nil Or Not htmlFile.Exists Then
		    mLastError = "The entry's page (" + relativeFile + ") is missing from the docset's documents."
		    Return ""
		  End If

		  Try
		    Var tis As TextInputStream = TextInputStream.Open(htmlFile)
		    tis.Encoding = Encodings.UTF8
		    Var html As String = tis.ReadAll
		    tis.Close
		    Return StripHTML(html)
		  Catch e As IOException
		    mLastError = "Could not read " + htmlFile.NativePath + ": " + e.Message
		    Return ""
		  End Try
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function HasDatabase() As Boolean
		  Return EnsureDatabase
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function EscapeShellArg(value As String) As String
		  // Wrap in single quotes for /bin/sh, escaping any embedded single
		  // quote as '\'' (close quote, escaped quote, reopen quote).
		  Return "'" + value.ReplaceAll("'", "'\''") + "'"
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function FindDocumentsFolder(root As FolderItem) As FolderItem
		  // Breadth-limited search for a folder literally named "Documents"
		  // inside the extracted archive tree — its depth varies by docset
		  // (e.g. "<Name>.docset/Contents/Resources/Documents").
		  If root = Nil Or Not root.Exists Then Return Nil

		  For i As Integer = 0 To root.Count - 1
		    Var item As FolderItem = root.ChildAt(i)
		    If item = Nil Or Not item.IsFolder Then Continue

		    If item.Name = "Documents" Then Return item

		    Var found As FolderItem = FindDocumentsFolder(item)
		    If found <> Nil Then Return found
		  Next i

		  Return Nil
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function ResolveDocumentPath(relativeFile As String) As FolderItem
		  // relativeFile uses "/" separators per the docset spec regardless of
		  // platform; walk it manually rather than relying on FolderItem's
		  // native-path parsing of a string containing "/".
		  Var result As FolderItem = mDocumentsPath
		  Var parts() As String = relativeFile.Split("/")
		  For Each part As String In parts
		    If part = "" Then Continue
		    If result = Nil Then Return Nil
		    result = result.Child(part)
		  Next part
		  Return result
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function Search(query As String, maxResults As Integer) As String
		  If Not EnsureDatabase Then Return ""
		  If query = "" Then Return ""

		  Try
		    Var rs As RowSet = mDB.SelectSQL("SELECT name, type, path FROM searchIndex WHERE name LIKE ?1 ORDER BY name LIMIT ?2", "%" + query + "%", maxResults)
		    If rs = Nil Then Return ""

		    Var lines() As String
		    While Not rs.AfterLastRow
		      lines.Add(rs.Column("name").StringValue + " (" + rs.Column("type").StringValue + ") — " + rs.Column("path").StringValue)
		      rs.MoveToNextRow
		    Wend

		    If lines.Count = 0 Then Return ""
		    Return String.FromArray(lines, EndOfLine)
		  Catch e As DatabaseException
		    Return ""
		  End Try
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function StripHTML(html As String) As String
		  Var re As New RegEx
		  re.SearchPattern = "<[^<>]+>"
		  re.ReplacementPattern = ""
		  re.Options.ReplaceAllMatches = True
		  Var text As String = re.Replace(html)

		  text = text.ReplaceAll("&nbsp;", " ")
		  text = text.ReplaceAll("&amp;", "&")
		  text = text.ReplaceAll("&lt;", "<")
		  text = text.ReplaceAll("&gt;", ">")
		  text = text.ReplaceAll("&quot;", """")
		  text = text.ReplaceAll("&#39;", "'")

		  Return text
		End Function
	#tag EndMethod


	#tag Property, Flags = &h21
		Private mBundlePath As FolderItem
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mDB As SQLiteDatabase
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mDocumentsPath As FolderItem
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mExtractError As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mHasDatabase As Boolean
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mLastError As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mName As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mTarixExtractAttempted As Boolean
	#tag EndProperty

	#tag ComputedProperty, Flags = &h0
		#tag Getter
			Get
			  Return mName
			End Get
		#tag EndGetter
		DocsetName As String
	#tag EndComputedProperty

	#tag ComputedProperty, Flags = &h0
		#tag Getter
			Get
			  Return mLastError
			End Get
		#tag EndGetter
		LastError As String
	#tag EndComputedProperty


	#tag ViewBehavior
		#tag ViewProperty
			Name="Name"
			Visible=true
			Group="ID"
			InitialValue=""
			Type="String"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="Index"
			Visible=true
			Group="ID"
			InitialValue="-2147483648"
			Type="Integer"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="Super"
			Visible=true
			Group="ID"
			InitialValue=""
			Type="String"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="Left"
			Visible=true
			Group="Position"
			InitialValue="0"
			Type="Integer"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="Top"
			Visible=true
			Group="Position"
			InitialValue="0"
			Type="Integer"
			EditorType=""
		#tag EndViewProperty
	#tag EndViewBehavior
End Class
#tag EndClass
