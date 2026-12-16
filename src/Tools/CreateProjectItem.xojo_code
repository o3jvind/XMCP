#tag Class
Protected Class CreateProjectItem
Inherits MCPKit.Tool
	#tag Method, Flags = &h0
		Sub Constructor()
		  Super.Constructor("create_project_item", "Creates a new project item in the Xojo IDE. First navigates to the target location (if specified), then creates the item using a DoCommand.")

		  Parameters.Add(New MCPKit.ToolParameter("item_type", MCPKit.ToolParameterTypes.String_, _
		  "The type of item to create. Valid values: NewClass, NewModule, NewMethod, NewProperty, " + _
		  "NewConstant, NewEvent, NewNote, NewMenuHandler, NewComputedProperty, NewSharedMethod, " + _
		  "NewSharedProperty, NewEnum, NewStructure, NewDelegate, NewInterface, NewWindow, " + _
		  "NewContainerControl, NewFolder, AddEventImplementation.", _
		  False, "", True))

		  Parameters.Add(New MCPKit.ToolParameter("parent_location", MCPKit.ToolParameterTypes.String_, _
		  "Optional dot-separated path to navigate to before creating the item (e.g. 'Module1').", _
		  True, "", False))

		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Function Run(args() As MCPKit.ToolArgument) As MCPKit.ToolResult
		  Var itemType As String = ""
		  Var parentLocation As String = ""
		  For Each arg As MCPKit.ToolArgument In args
		    If arg.Name = "item_type" Then
		      itemType = arg.Value.StringValue
		    ElseIf arg.Name = "parent_location" Then
		      parentLocation = arg.Value.StringValue
		    End If
		  Next arg

		  If itemType = "" Then
		    Return MCPKit.ToolResult.Failure("The item_type parameter is required.")
		  End If

		  // Validate the item type.
		  Var validTypes() As String = Array("NewClass", "NewModule", "NewMethod", "NewProperty", _
		  "NewConstant", "NewEvent", "NewNote", "NewMenuHandler", "NewComputedProperty", _
		  "NewSharedMethod", "NewSharedProperty", "NewEnum", "NewStructure", "NewDelegate", _
		  "NewInterface", "NewWindow", "NewContainerControl", "NewFolder", "AddEventImplementation")

		  Var isValid As Boolean = False
		  For Each vt As String In validTypes
		    If vt = itemType Then
		      isValid = True
		      Exit
		    End If
		  Next vt

		  If Not isValid Then
		    Return MCPKit.ToolResult.Failure("Invalid item_type: " + itemType + ". See tool description for valid values.")
		  End If

		  Var script As String = ""

		  If parentLocation <> "" Then
		    script = NavigationScript(parentLocation) + EndOfLine + _
		    "If Not navOK Then" + EndOfLine + _
		    "  Print """ + NavigationErrorText(parentLocation) + """" + EndOfLine + _
		    "Else" + EndOfLine + _
		    "  DoCommand """ + itemType + """" + EndOfLine + _
		    "  Print ""Created " + itemType + " at: "" + Location" + EndOfLine + _
		    "End If"
		  Else
		    script = "DoCommand """ + itemType + """" + EndOfLine + _
		    "Print ""Created " + itemType + " at: "" + Location"
		  End If

		  If App.IDE = Nil Then
		    Return MCPKit.ToolResult.Failure("Xojo IDE is not connected. Start the IDE and restart XMCP.")
		  End If
		  
		  Return App.IDE.RunScript(script)

		End Function
	#tag EndMethod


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
		#tag ViewProperty
			Name="Description"
			Visible=false
			Group="Behavior"
			InitialValue=""
			Type="String"
			EditorType="MultiLineEditor"
		#tag EndViewProperty
	#tag EndViewBehavior
End Class
#tag EndClass
