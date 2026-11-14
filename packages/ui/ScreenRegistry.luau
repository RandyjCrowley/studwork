--!strict
-- Shared by the facade and ToastHost; no dependency cycle through UI/init.
local Screens = require(script.Parent.Screens)
return Screens.new()
