-- Replaces youcubeapi.lua of an installed YouCube client with this server's version
local url = "https://my-youcube-server-production.up.railway.app/client/youcubeapi.lua"

local target
for _, dir in ipairs({ ".", "lib", "apis", "modules", "/", "/lib", "/apis", "/modules", "/Program_Files/YouCube/lib" }) do
    local path = fs.combine(dir, "youcubeapi.lua")
    if fs.exists(path) then
        target = path
        break
    end
end
if not target then
    error("youcubeapi.lua not found: install YouCube first", 0)
end

local response = assert(http.get(url))
local code = response.readAll()
response.close()

local file = assert(fs.open(target, "w"))
file.write(code)
file.close()
print("Updated " .. target)
