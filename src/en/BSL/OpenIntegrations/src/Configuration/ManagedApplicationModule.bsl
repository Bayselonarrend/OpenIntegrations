#Region EventHandlers

&Before("OnStart")
Procedure OPI_OnStart()

    #If Not WebClient Then

        OPI_ExtensionManagement.UpdateAddInsAfterRestart();

    #EndIf

EndProcedure

#EndRegion
