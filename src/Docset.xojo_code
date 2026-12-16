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
		Private Function ArticleContent(html As String) As String
		  // The page's own content, without the navigation, sidebar and footer
		  // that every page of a docset repeats. XDOX's MBSDocsetParser does the
		  // same with a marker specific to the MBS docset (ContentStartPosition,
		  // BodyEndPosition); these are the markers of the two generators Xojo's
		  // docsets come from, measured on Zeal's docsets:
		  // - Sphinx (Xojo_Contrib, and Xojo's own docs since 2022r1.1): the
		  //   tag carrying itemprop="articleBody", up to <footer. Better Xojo
		  //   Help cuts its pages at the same two markers.
		  // - MediaWiki (Zeal's Xojo docset, an export of the old wiki): the tag
		  //   carrying id="mw-content-text", up to class="printfooter".
		  // Any other page: its <body>, or all of it if it has none.
		  //
		  // Byte offsets throughout: every marker is ASCII, so they always land
		  // on character boundaries, and IndexOfBytes doesn't rescan a UTF-8
		  // string from its start the way the character-based IndexOf does.
		  Var starts() As String = Array("itemprop=""articleBody""", "id=""mw-content-text""")
		  Var ends() As String = Array("<footer", "class=""printfooter""")

		  For i As Integer = 0 To starts.LastIndex
		    Var marker As Integer = html.IndexOfBytes(0, starts(i))
		    If marker < 0 Then Continue
		    Var tagEnd As Integer = html.IndexOfBytes(marker, ">")
		    If tagEnd < 0 Then Continue

		    Var contentStart As Integer = tagEnd + 1

		    // Zeal's Xojo_Contrib pages carry the articleBody tag inside an HTML
		    // comment, so the content starts mid-comment: if a "-->" comes before
		    // the next "<!--", start after it.
		    Var commentClose As Integer = html.IndexOfBytes(contentStart, "-->")
		    Var commentOpen As Integer = html.IndexOfBytes(contentStart, "<!--")
		    If commentClose >= 0 And (commentOpen < 0 Or commentClose < commentOpen) Then contentStart = commentClose + 3

		    Var contentEnd As Integer = html.IndexOfBytes(contentStart, ends(i))
		    If contentEnd < 0 Then contentEnd = html.Bytes
		    Return html.MiddleBytes(contentStart, contentEnd - contentStart)
		  Next

		  Var bodyOpen As Integer = IndexOfTagText(html, 0, "<body")
		  If bodyOpen < 0 Then Return html
		  Var bodyStart As Integer = html.IndexOfBytes(bodyOpen, ">")
		  If bodyStart < 0 Then Return html
		  bodyStart = bodyStart + 1

		  Var bodyEnd As Integer = IndexOfTagText(html, bodyStart, "</body")
		  If bodyEnd < 0 Then bodyEnd = html.Bytes
		  Return html.MiddleBytes(bodyStart, bodyEnd - bodyStart)
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function AttributeValue(tagText As String, attributeName As String) As String
		  // The value of one attribute in a single tag's text, quoted with " or
		  // '. The leading space keeps "href" from matching "data-href".
		  Var at As Integer = tagText.IndexOf(" " + attributeName + "=")
		  If at < 0 Then Return ""

		  Var valueStart As Integer = at + attributeName.Length + 2
		  Var quote As String = tagText.Middle(valueStart, 1)
		  If quote <> """" And quote <> "'" Then Return ""

		  Var valueEnd As Integer = tagText.IndexOf(valueStart + 1, quote)
		  If valueEnd < 0 Then Return ""
		  Return tagText.Middle(valueStart + 1, valueEnd - valueStart - 1)
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function CleanText(text As String) As String
		  // As MBSDocsetParser.CleanText: decode entities, trim every line and
		  // collapse runs of blank lines - which StripTags leaves plenty of, one
		  // line break per block tag - except inside ``` code blocks, whose
		  // indentation and blank lines belong to the code.
		  Var s As String = DecodeEntities(text)
		  s = s.ReplaceAll(Chr(13) + Chr(10), Chr(10)).ReplaceAll(Chr(13), Chr(10))

		  Var result() As String
		  Var blankRun As Boolean = False
		  Var inFence As Boolean = False
		  For Each line As String In s.Split(Chr(10))
		    Var trimmed As String = line.Trim
		    If Not inFence Then
		      // Collapse the runs of spaces that source whitespace leaves, and
		      // the spaces around the tab that separates table cells.
		      While trimmed.IndexOf("  ") >= 0
		        trimmed = trimmed.ReplaceAll("  ", " ")
		      Wend
		      While trimmed.IndexOf(" " + Chr(9)) >= 0 Or trimmed.IndexOf(Chr(9) + " ") >= 0
		        trimmed = trimmed.ReplaceAll(" " + Chr(9), Chr(9)).ReplaceAll(Chr(9) + " ", Chr(9))
		      Wend
		    End If
		    If trimmed = "```" Then
		      result.Add(trimmed)
		      inFence = Not inFence
		      blankRun = False
		      Continue
		    End If

		    If inFence Then
		      result.Add(line)
		      Continue
		    End If

		    If trimmed = "" Then
		      If Not blankRun And result.Count > 0 Then result.Add("")
		      blankRun = True
		    Else
		      result.Add(trimmed)
		      blankRun = False
		    End If
		  Next

		  While result.Count > 0 And result(result.LastIndex) = ""
		    result.RemoveAt(result.LastIndex)
		  Wend

		  Return String.FromArray(result, Chr(10))
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function DecodeEntities(text As String) As String
		  // Named entities as in MBSDocsetParser.DecodeEntities, then numeric
		  // ones (decimal and hex), then &amp; last. Decoding &amp; first, as
		  // MBSDocsetParser does, turns an escaped "&amp;lt;" into "<" instead
		  // of the text "&lt;" the page shows.
		  Var s As String = text
		  s = s.ReplaceAllBytes("&nbsp;", " ")
		  s = s.ReplaceAllBytes("&lt;", "<")
		  s = s.ReplaceAllBytes("&gt;", ">")
		  s = s.ReplaceAllBytes("&quot;", """")
		  s = s.ReplaceAllBytes("&apos;", "'")
		  s = s.ReplaceAllBytes("&rsquo;", "'")
		  s = s.ReplaceAllBytes("&lsquo;", "'")
		  s = s.ReplaceAllBytes("&rdquo;", """")
		  s = s.ReplaceAllBytes("&ldquo;", """")
		  s = s.ReplaceAllBytes("&mdash;", "-")
		  s = s.ReplaceAllBytes("&ndash;", "-")
		  s = s.ReplaceAllBytes("&hellip;", "...")

		  // Numeric entities, collected as whole slices between them rather
		  // than one character at a time, as in StripTags.
		  Var parts() As String
		  Var n As Integer = s.Bytes
		  Var plainStart As Integer = 0
		  Var i As Integer = s.IndexOfBytes(0, "&#")
		  While i >= 0
		    Var semi As Integer = s.IndexOfBytes(i, ";")
		    Var code As Integer = 0
		    If semi > i + 2 And semi - i <= 10 Then code = EntityCodePoint(s.MiddleBytes(i + 2, semi - i - 2))

		    If code > 0 Then
		      If i > plainStart Then parts.Add(s.MiddleBytes(plainStart, i - plainStart))
		      parts.Add(Encodings.UTF8.Chr(code))
		      plainStart = semi + 1
		      i = s.IndexOfBytes(plainStart, "&#")
		    Else
		      i = s.IndexOfBytes(i + 2, "&#")
		    End If
		  Wend
		  If n > plainStart Then parts.Add(s.MiddleBytes(plainStart, n - plainStart))

		  Return String.FromArray(parts, "").ReplaceAllBytes("&amp;", "&")
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function EntityCodePoint(entityBody As String) As Integer
		  // The code point a numeric entity's body ("160" or "xA0") stands for,
		  // or 0 if it isn't one. Checked character by character first because
		  // Integer.FromString and FromHex raise an exception on other input,
		  // and "&#" followed by something else does turn up in pages.
		  Var isHex As Boolean = entityBody.BeginsWith("x")
		  Var digits As String = entityBody
		  If isHex Then digits = entityBody.Middle(1)
		  If digits = "" Or digits.Length > 8 Then Return 0

		  Var allowed As String = "0123456789"
		  If isHex Then allowed = "0123456789abcdef" // IndexOf ignores case
		  For Each ch As String In digits.Characters
		    If allowed.IndexOf(ch) < 0 Then Return 0
		  Next

		  Var value As Integer
		  Try
		    If isHex Then
		      value = Integer.FromHex(digits)
		    Else
		      value = Integer.FromString(digits)
		    End If
		  Catch e As RuntimeException
		    Return 0
		  End Try

		  // Not a character: out of range, or a UTF-16 surrogate half.
		  If value <= 0 Or value > &h10FFFF Then Return 0
		  If value >= &hD800 And value <= &hDFFF Then Return 0
		  Return value
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function FencedCode(code As String) As String
		  // A code block's text as a ``` fenced block on its own lines, without
		  // the line breaks a generator leaves at its start or end; "" when the
		  // block holds only whitespace.
		  Var s As String = code
		  While s.BeginsWith(Chr(10)) Or s.BeginsWith(Chr(13))
		    s = s.Middle(1)
		  Wend
		  While s.EndsWith(Chr(10)) Or s.EndsWith(Chr(13))
		    s = s.Left(s.Length - 1)
		  Wend
		  If s.Trim = "" Then Return ""
		  Return Chr(10) + "```" + Chr(10) + s + Chr(10) + "```" + Chr(10)
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function IndexOfTagText(html As String, start As Integer, lowerText As String) As Integer
		  // Byte position of lowerText or its uppercase form, whichever comes
		  // first. Tag names are case-insensitive and IndexOfBytes is not, and
		  // docsets use both cases (MBS writes </BODY>).
		  Var lowerAt As Integer = html.IndexOfBytes(start, lowerText)
		  Var upperAt As Integer = html.IndexOfBytes(start, lowerText.Uppercase)
		  If lowerAt < 0 Then Return upperAt
		  If upperAt < 0 Then Return lowerAt
		  If lowerAt < upperAt Then Return lowerAt
		  Return upperAt
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function InlineText(html As String) As String
		  // The text inside a link or a <pre> block: tags dropped but their text
		  // kept (syntax highlighting wraps every token in a <span>), and <br>
		  // turned into a line break, which some generators use inside <pre>
		  // instead of a real one. MBSDocsetParser.ExtractInlineText does the same.
		  Var parts() As String
		  Var n As Integer = html.Bytes
		  Var plainStart As Integer = 0
		  Var i As Integer = html.IndexOfBytes(0, "<")
		  While i >= 0
		    If i > plainStart Then parts.Add(html.MiddleBytes(plainStart, i - plainStart))

		    Var tagEnd As Integer = html.IndexOfBytes(i, ">")
		    If tagEnd < 0 Then
		      plainStart = n
		      Exit
		    End If

		    If TagName(html.MiddleBytes(i + 1, tagEnd - i - 1)) = "br" Then parts.Add(Chr(10))
		    plainStart = tagEnd + 1
		    i = html.IndexOfBytes(plainStart, "<")
		  Wend
		  If n > plainStart Then parts.Add(html.MiddleBytes(plainStart, n - plainStart))

		  Return String.FromArray(parts, "")
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function MatchingDivClose(html As String, start As Integer) As Integer
		  // Byte position of the </div> that closes a <div> whose content starts
		  // at start, counting the <div>s nested inside it; -1 if there is none.
		  Var depth As Integer = 1
		  Var pos As Integer = start
		  While depth > 0
		    Var openAt As Integer = IndexOfTagText(html, pos, "<div")
		    Var closeAt As Integer = IndexOfTagText(html, pos, "</div>")
		    If closeAt < 0 Then Return -1
		    If openAt >= 0 And openAt < closeAt Then
		      depth = depth + 1
		      pos = openAt + 4
		    Else
		      depth = depth - 1
		      If depth = 0 Then Return closeAt
		      pos = closeAt + 6
		    End If
		  Wend
		  Return -1
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function SourceLineBreaksRemoved(html As String) As String
		  // The line breaks in a code block's HTML source dropped, for a block
		  // that marks its lines with <br>: a browser shows a source line break
		  // there as nothing more than the <br> already gives.
		  Return html.ReplaceAllBytes(Chr(13), "").ReplaceAllBytes(Chr(10), "")
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function SourceWhitespaceAsSpaces(text As String) As String
		  // Line breaks and tabs in HTML source are layout, not content: a
		  // browser shows each as a space. Runs of spaces are collapsed later,
		  // in CleanText.
		  Return text.ReplaceAllBytes(Chr(13), " ").ReplaceAllBytes(Chr(10), " ").ReplaceAllBytes(Chr(9), " ")
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function StripHTML(html As String) As String
		  // A page's HTML as readable text, after XDOX's MBSDocsetParser: keep
		  // only the article, strip the tags in one pass, then tidy the text.
		  Return CleanText(StripTags(ArticleContent(html)))
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function StripTags(html As String) As String
		  // Single-pass tag stripper after MBSDocsetParser.StripTags, which XMCP's
		  // author wrote for the same job on the MBS docset:
		  // - script, style, noscript, button and svg are dropped with their
		  //   contents, not just their tags. Otherwise their code comes back as
		  //   page text (Zeal's Xojo docset has six scripts per page), and each
		  //   code sample's copy button adds its icon's "Copy to clipboard".
		  // - <pre> becomes a ``` fenced block with its line breaks kept, and so
		  //   does the old Xojo wiki's <div class="codesnippet">, which marks
		  //   its lines with <br> and keeps the indentation after each one.
		  // - A table's caption gets a line of its own, before the header row.
		  // - A link with an http(s) target becomes [text](url); any other link
		  //   keeps only its text, as a docset-relative path means nothing to
		  //   the reader. (MBSDocsetParser rewrites those to the MBS website,
		  //   which only works for that one docset.)
		  // - Block-level closing tags and <br> become a line break, so
		  //   paragraphs, rows and list items keep their own lines.
		  // - Line breaks and tabs in the page source become spaces, as they do
		  //   in a browser (MBSDocsetParser keeps them, which splits a sentence
		  //   wherever the source wrapped it). Inside a table cell a block tag
		  //   gives a space too, and each cell ends with a tab, so a table row
		  //   stays one line: Sphinx wraps every cell's text in its own <p>.
		  // - Hidden text is kept: no stylesheet is applied here. On Xojo's
		  //   Sphinx pages that includes <p class="forsearch">, which holds each
		  //   member's full name (JSONItem.Add) - useful to the reader.
		  // - Comments go; they can contain ">", so they end at "-->".
		  //
		  // Text between tags is collected as whole slices, by byte offset, rather
		  // than one character at a time: per-character scanning and growing one
		  // string with "+" are both quadratic on large pages.
		  Var parts() As String
		  Var n As Integer = html.Bytes
		  Var plainStart As Integer = 0
		  Var cellDepth As Integer = 0
		  Var i As Integer = html.IndexOfBytes(0, "<")

		  While i >= 0
		    If i > plainStart Then parts.Add(SourceWhitespaceAsSpaces(html.MiddleBytes(plainStart, i - plainStart)))

		    If html.MiddleBytes(i, 4) = "<!--" Then
		      Var commentEnd As Integer = html.IndexOfBytes(i + 4, "-->")
		      If commentEnd < 0 Then
		        plainStart = n
		        Exit
		      End If
		      plainStart = commentEnd + 3
		      i = html.IndexOfBytes(plainStart, "<")
		      Continue
		    End If

		    Var tagEnd As Integer = html.IndexOfBytes(i, ">")
		    If tagEnd < 0 Then
		      plainStart = n
		      Exit
		    End If

		    Var tagText As String = html.MiddleBytes(i, tagEnd - i + 1)
		    Var name As String = TagName(html.MiddleBytes(i + 1, tagEnd - i - 1))
		    Var selfClosing As Boolean = html.MiddleBytes(tagEnd - 1, 1) = "/"
		    Var next_ As Integer = tagEnd + 1

		    Select Case name
		    Case "script", "style", "noscript", "button", "svg"
		      If Not selfClosing Then
		        Var closeAt As Integer = IndexOfTagText(html, tagEnd + 1, "</" + name)
		        If closeAt < 0 Then
		          plainStart = n
		          Exit
		        End If
		        Var closeEnd As Integer = html.IndexOfBytes(closeAt, ">")
		        If closeEnd < 0 Then
		          plainStart = n
		          Exit
		        End If
		        next_ = closeEnd + 1
		      End If

		    Case "pre"
		      Var closeAt As Integer = IndexOfTagText(html, tagEnd + 1, "</pre>")
		      If closeAt >= 0 Then
		        parts.Add(FencedCode(InlineText(html.MiddleBytes(tagEnd + 1, closeAt - tagEnd - 1))))
		        next_ = closeAt + 6
		      End If

		    Case "div"
		      // The old Xojo wiki (MediaWiki) puts code in <div class="codesnippet">
		      // instead of <pre>: one <br /> per line, the indentation as spaces
		      // after it. Fenced like <pre>, so CleanText keeps those spaces.
		      Var classList As String = " " + AttributeValue(tagText, "class") + " "
		      If Not selfClosing And classList.IndexOf(" codesnippet ") >= 0 Then
		        Var closeAt As Integer = MatchingDivClose(html, tagEnd + 1)
		        If closeAt >= 0 Then
		          Var snippet As String = html.MiddleBytes(tagEnd + 1, closeAt - tagEnd - 1)
		          parts.Add(FencedCode(InlineText(SourceLineBreaksRemoved(snippet))))
		          next_ = closeAt + 6
		        End If
		      End If

		    Case "a"
		      Var closeAt As Integer = IndexOfTagText(html, tagEnd + 1, "</a>")
		      If closeAt >= 0 Then
		        Var linkText As String = InlineText(html.MiddleBytes(tagEnd + 1, closeAt - tagEnd - 1)).Trim
		        Var href As String = AttributeValue(tagText, "href")
		        If linkText <> "" And (href.BeginsWith("http://") Or href.BeginsWith("https://")) Then
		          parts.Add("[" + linkText + "](" + href + ")")
		        Else
		          parts.Add(linkText)
		        End If
		        next_ = closeAt + 4
		      End If

		    Case "td", "th"
		      If Not selfClosing Then cellDepth = cellDepth + 1

		    Case "/td", "/th"
		      If cellDepth > 0 Then cellDepth = cellDepth - 1
		      parts.Add(Chr(9))

		    Case "br", "/p", "/div", "/tr", "/li", "/dt", "/dd", "/table", "/ul", "/ol", "/caption", _
		      "/h1", "/h2", "/h3", "/h4", "/h5", "/h6", "/blockquote", "/section"
		      If name = "/tr" Or name = "/table" Then cellDepth = 0
		      If cellDepth > 0 Then
		        parts.Add(" ")
		      Else
		        parts.Add(Chr(10))
		      End If
		    End Select

		    plainStart = next_
		    i = html.IndexOfBytes(plainStart, "<")
		  Wend
		  If n > plainStart Then parts.Add(SourceWhitespaceAsSpaces(html.MiddleBytes(plainStart, n - plainStart)))

		  Return String.FromArray(parts, "")
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function TagName(tagBody As String) As String
		  // The lowercase name of a tag from the text between its < and >:
		  // "pre id=x" gives "pre", "/P" gives "/p", "br/" gives "br".
		  Var name As String = tagBody.Lowercase
		  For Each separator As String In Array(" ", Chr(9), Chr(10), Chr(13))
		    Var at As Integer = name.IndexOf(separator)
		    If at >= 0 Then name = name.Left(at)
		  Next
		  While name.Length > 1 And name.EndsWith("/")
		    name = name.Left(name.Length - 1)
		  Wend
		  Return name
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
