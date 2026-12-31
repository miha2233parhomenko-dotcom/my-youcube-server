-- Modified copy of CC-YouCube/client (GPL-3.0, see LICENSE.txt):
-- faster frame decoding, late frames are dropped, video follows the audio clock,
-- player with pause, seeking and 2x speed.

--[[- Lua library for accessing [YouCub's API](https://commandcracker.github.io/YouCube/)
    @module youcubeapi
]]

--[[ youcubeapi.lua
_   _ ____ _  _ ____ _  _ ___  ____ ____ ___  _
 \_/  |  | |  | |    |  | |__] |___ |__| |__] |
  |   |__| |__| |___ |__| |__] |___ |  | |    |
]]

--[[- "wrapper" for accessing [YouCub's API](https://commandcracker.github.io/YouCube/)
    @type API
    @usage Example:

        local youcubeapi  = require("youcubeapi")
        local api         = youcubeapi.API.new()
        api:detect_bestest_server()
        api:request_media(url)
        local data = api.websocket.receive()
]]
local API = {}

--- Create's a new API instance.
-- @param websocket [Websocket](https://tweaked.cc/module/http.html#ty:Websocket) The websocket.
-- @treturn API instance
function API.new(websocket)
    return setmetatable({
        websocket = websocket,
    }, { __index = API })
end

-- Look at the [Documentation](https://commandcracker.github.io/YouCube/) for moor information
-- Contact the server owner on Discord, when the server is down
local servers = {
    "ws://127.0.0.1:5000", -- Your server!
    "wss://us-ky.youcube.knijn.one", -- By EmmaKnijn
    "wss://youcube.knijn.one", -- By EmmaKnijn
    "wss://youcube.onrender.com", -- By Commandcracker#8528
}

if settings then
    local server = settings.get("youcube.server")
    if server then
        table.insert(servers, 1, server)
    end
end

local function websocket_with_timeout(_url, _headers, _timeout)
    if http.websocketAsync then
        local websocket, websocket_error = http.websocketAsync(_url, _headers)
        if not websocket then
            return false, websocket_error
        end

        local timerID = os.startTimer(_timeout)

        while true do
            local event, param1, param2 = os.pullEvent()

            -- TODO: Close web-socket when the connection succeeds after the timeout
            if event == "websocket_success" and param1 == _url then
                return param2
            elseif event == "websocket_failure" and param1 == _url then
                return false, param2
            elseif event == "timer" and param1 == timerID then
                return false, "Timeout"
            end
        end
    end

    -- use websocket without timeout
    -- when the CC version dos not support websocketAsync
    return http.websocket(_url, _headers)
end

--- Connects to a YouCub Server
function API:detect_bestest_server(_server, _verbose)
    if _server then
        table.insert(servers, 1, _server)
    end

    for i = 1, #servers do
        local server = servers[i]
        local ok, err = http.checkURL(server:gsub("^ws://", "http://"):gsub("^wss://", "https://"))

        if ok then
            if _verbose then
                print("Trying to connect to:", server)
            end
            local websocket, websocket_error = websocket_with_timeout(server, nil, 5)

            if websocket ~= false then
                term.write("Using the YouCube server: ")
                term.setTextColor(colors.blue)
                print(server)
                term.setTextColor(colors.white)
                self.websocket = websocket
                break
            elseif i == #servers then
                error(websocket_error)
            elseif _verbose then
                print(websocket_error)
            end
        elseif i == #servers then
            error(err)
        elseif _verbose then
            print(err)
        end
    end
end

--- Receive data from The YouCub Server
-- @tparam string filter action filter
-- @treturn table retval data
function API:receive(filter)
    local status, retval = pcall(self.websocket.receive)
    if not status then
        error("Lost connection to server\n" .. retval)
    end

    if retval == nil then
        error("Received empty message or max message size exceeded")
    end

    -- Frames and audio left over from an interrupted playback
    if retval:sub(1, 1) ~= "{" then
        return self:receive(filter)
    end

    -- Audio and video wait at the same time: don't parse the other one's (large) message
    if filter and not retval:find('"action"%s*:%s*"' .. filter .. '"') then
        return self:receive(filter)
    end

    local data, err = textutils.unserialiseJSON(retval)

    if data == nil then
        error("Failed to parse message\n" .. err)
    end

    if filter then
        --if type(filter) == "table" then
        --    if not filter[data.action] then
        --        return self:receive(filter)
        --    end
        --else
        if data.action ~= filter then
            return self:receive(filter)
        end
    end

    return data
end

--- Send data to The YouCub Server
-- @tparam table data data to send
function API:send(data)
    local status, retval = pcall(self.websocket.send, textutils.serialiseJSON(data))
    if not status then
        error("Lost connection to server\n" .. retval)
    end
end

--[[- [Base64](https://wikipedia.org/wiki/Base64) functions
    @type Base64
]]
local Base64 = {}

local b64str = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

local b64val = {}
for i = 1, #b64str do
    b64val[b64str:byte(i)] = i - 1
end

--- Decode base64 string
-- @tparam string str base64 string
-- @treturn string string decoded string
function Base64.decode(str)
    local out, n = {}, 0
    local byte, char, floor = string.byte, string.char, math.floor
    for i = 1, #str - 3, 4 do
        local a, b, c, d = byte(str, i, i + 3)
        local v = b64val[a] * 262144 + b64val[b] * 4096 + (b64val[c] or 0) * 64 + (b64val[d] or 0)
        n = n + 1
        if d == 61 then -- "=" padding
            if c == 61 then
                out[n] = char(floor(v / 65536))
            else
                out[n] = char(floor(v / 65536), floor(v / 256) % 256)
            end
        else
            out[n] = char(floor(v / 65536), floor(v / 256) % 256, v % 256)
        end
    end
    return table.concat(out)
end

--- Request a `16 * 1024` bit chunk
-- @tparam number chunkindex The chunkindex
-- @tparam string id Media id
-- @treturn bytes chunk `16 * 1024` bit chunk
function API:get_chunk(chunkindex, id)
    self:send({
        ["action"] = "get_chunk",
        ["chunkindex"] = chunkindex,
        ["id"] = id,
    })
    return Base64.decode(self:receive("chunk").chunk)
end

--- Get 32vid
-- @tparam number line The line to return
-- @tparam string id Media id
-- @tparam number width Video width
-- @tparam number height Video height
-- @treturn string line one line of the given 32vid
function API:get_vid(tracker, id, width, height)
    self:send({
        ["action"] = "get_vid",
        ["tracker"] = tracker,
        ["id"] = id,
        ["width"] = width * 2,
        ["height"] = height * 3,
    })
    return self:receive("vid")
end

--- Request media
-- @tparam string url Url or Search Term
--@treturn table json response
function API:request_media(url, width, height)
    local request = {
        ["action"] = "request_media",
        ["url"] = url,
    }
    if width and height then
        request.width = width * 2
        request.height = height * 3
    end
    self:send(request)
    --return self:receive({ ["media"] = true, ["status"] = true })
end

--- Handshake - get Server capabilities and version
--@treturn table json response
function API:handshake()
    self:send({
        ["action"] = "handshake",
    })
    return self:receive("handshake")
end

--[[- Abstraction for Audio Devices
    @type AudioDevice
]]
local AudioDevice = {}

--- Create's a new AudioDevice instance.
-- @tparam table object Base values
-- @treturn AudioDevice instance
function AudioDevice.new(object)
    -- @type AudioDevice
    local self = object or {}

    function self:validate() end

    function self:setLabel(lable) end

    function self:write(chunk) end

    function self:play() end

    function self:reset() end

    function self:setVolume(volume) end

    return self
end

--[[- @{AudioDevice} from a Speaker
    @type Speaker
    @usage Example:

        local youcubeapi  = require("youcubeapi")
        local speaker     = peripheral.find("speaker")
        local audiodevice = youcubeapi.Speaker.new(speaker)
]]
local Speaker = {}

-- When the current audio started playing (ms). The video follows this clock.
local audio_start

local decoder
local status, dfpwm = pcall(require, "cc.audio.dfpwm")

if status then
    decoder = dfpwm.make_decoder()
end

--- Create's a new Tape instance.
-- @tparam speaker speaker The speaker
-- @treturn AudioDevice|Speaker instance
function Speaker.new(speaker)
    local self = AudioDevice.new({ speaker = speaker })

    function self:validate()
        if not decoder then
            return "This ComputerCraft version dos not support DFPWM"
        end
    end

    function self:setVolume(volume)
        self.volume = volume
    end

    function self:write(chunk)
        local buffer = decoder(chunk)
        while not self.speaker.playAudio(buffer, self.volume) do
            os.pullEvent("speaker_audio_empty")
        end
        audio_start = audio_start or os.epoch("utc")
    end

    function self:reset()
        audio_start = nil
    end

    return self
end

--[[- @{AudioDevice} from a [Computronics tape_drive](https://wiki.vexatos.com/wiki:computronics:tape)
    @type Tape
    @usage Example:

        local youcubeapi  = require("youcubeapi")
        local tape_drive  = peripheral.find("tape_drive")
        local audiodevice = youcubeapi.Tape.new(tape_drive)
]]
local Tape = {}

--- Create's a new Tape instance.
-- @tparam tape tape The tape_drive
-- @treturn AudioDevice|Tape instance
function Tape.new(tape)
    local self = AudioDevice.new({ tape = tape })

    function self:validate()
        if not self.tape.isReady() then
            return "You need to insert a tape"
        end
    end

    function self:setVolume(volume)
        if volume then
            self.tape.setVolume(volume)
        end
    end

    function self:play(chunk)
        self.tape.seek(-self.tape.getSize())
        self.tape.play()
    end

    function self:write(chunk)
        self.tape.write(chunk)
    end

    function self:setLabel(lable)
        self.tape.setLabel(lable)
    end

    function self:reset()
        -- based on https://github.com/Vexatos/Computronics/blob/b0ade53cab10529dbe91ebabfa882d1b4b21fa90/src/main/resources/assets/computronics/lua/peripheral/tape_drive/programs/tape_drive/tape#L109-L123
        local size = self.tape.getSize()
        self.tape.stop()
        self.tape.seek(-size)
        self.tape.stop()
        self.tape.seek(-90000)
        local s = string.rep(string.char(170), 8192)
        for i = 1, size + 8191, 8192 do
            self.tape.write(s)
        end
        self.tape.seek(-size)
        self.tape.seek(-90000)
    end

    return self
end

--[[- Abstract object for filling a @{Buffer}
    @type Filler
]]
local Filler = {}

--- Create's a new Filler instance.
-- @treturn Filler instance
function Filler.new()
    local self = {}
    function self:next() end

    return self
end

--[[- @{Filler} for Audio
    @type AudioFiller
]]
local AudioFiller = {}

--- Create's a new AudioFiller instance.
-- @tparam API youcubeapi API object
-- @tparam string id Media id
-- @treturn AudioFiller|Filler instance
function AudioFiller.new(youcubeapi, id)
    local self = {
        id = id,
        chunkindex = 0,
        youcubeapi = youcubeapi,
    }

    function self:next()
        local response = self.youcubeapi:get_chunk(self.chunkindex, self.id)
        self.chunkindex = self.chunkindex + 1
        return response
    end

    return self
end

--[[- @{Filler} for Video
    @type VideoFiller
]]
local VideoFiller = {}

--- Create's a new VideoFiller instance.
-- @tparam API youcubeapi API object
-- @tparam string id Media id
-- @tparam number width Video width
-- @tparam number height Video height
-- @treturn VideoFiller|Filler instance
function VideoFiller.new(youcubeapi, id, width, height)
    local self = {
        id = id,
        width = width,
        height = height,
        tracker = 0,
        youcubeapi = youcubeapi,
    }

    function self:next()
        local response = self.youcubeapi:get_vid(self.tracker, self.id, self.width, self.height)
        for i = 1, #response.lines do
            self.tracker = self.tracker + #response.lines[i] + 1
        end
        return response.lines
    end

    return self
end

--[[- Buffers Data
    @type Buffer
]]
local Buffer = {}

--- Create's a new Buffer instance.
-- @tparam Filler filler filler instance
-- @tparam number size buffer limit
-- @treturn Buffer instance
function Buffer.new(filler, size)
    local self = {
        filler = filler,
        size = size,
    }
    self.buffer = {}

    function self:next()
        while #self.buffer == 0 do
            os.pullEvent()
        end -- Wait until next is available
        local next = self.buffer[1]
        table.remove(self.buffer, 1)
        return next
    end

    function self:fill()
        if #self.buffer < self.size then
            local next = filler:next()
            if type(next) == "table" then
                for i = 1, #next do
                    self.buffer[#self.buffer + 1] = next[i]
                end
            else
                self.buffer[#self.buffer + 1] = next
            end
            return true
        end
        return false
    end

    return self
end

local currnt_palette = {}

for i = 0, 15 do
    local r, g, b = term.getPaletteColour(2 ^ i)
    currnt_palette[i] = { r, g, b }
end

local function reset_term()
    for i = 0, 15 do
        term.setPaletteColor(2 ^ i, currnt_palette[i][1], currnt_palette[i][2], currnt_palette[i][3])
    end
    term.setBackgroundColor(colors.black)
    term.setTextColor(colors.white)
    term.clear()
    term.setCursorPos(1, 1)
end

local hex = {}
for i = 0, 15 do
    hex[i] = ("%x"):format(i)
end

--- Decode one 32vid line and draw it
local function draw_frame(frame, string_unpack)
    local mode = frame:match("^!CP([CD])")
    if not mode then
        error("Invalid file")
    end
    local b64data
    if mode == "C" then
        local len = tonumber(frame:sub(5, 8), 16)
        b64data = frame:sub(9, len + 8)
    else
        local len = tonumber(frame:sub(5, 16), 16)
        b64data = frame:sub(17, len + 16)
    end
    local data = Base64.decode(b64data)
    -- TODO: maybe verify checksums?
    assert(data:sub(1, 4) == "\0\0\0\0" and data:sub(9, 16) == "\0\0\0\0\0\0\0\0", "Invalid file")
    local width, height = string_unpack("HH", data, 5)

    -- Characters and colours are run-length encoded: copy whole runs, not single cells
    local pos, value, n = 17, nil, 0
    local text = {}
    for y = 1, height do
        local row, x = {}, 0
        while x < width do
            if n == 0 then
                value, n, pos = string_unpack("c1B", data, pos)
            end
            local take = math.min(n, width - x)
            row[#row + 1] = value:rep(take)
            x, n = x + take, n - take
        end
        text[y] = table.concat(row)
    end
    n = 0
    for y = 1, height do
        local fg, bg, x = {}, {}, 0
        while x < width do
            if n == 0 then
                value, n, pos = string_unpack("BB", data, pos)
            end
            local take = math.min(n, width - x)
            fg[#fg + 1] = hex[value % 16]:rep(take)
            bg[#bg + 1] = hex[math.floor(value / 16)]:rep(take)
            x, n = x + take, n - take
        end
        term.setCursorPos(1, y)
        term.blit(text[y], table.concat(fg), table.concat(bg))
    end
    local r, g, b
    for i = 0, 15 do
        r, g, b, pos = string_unpack("BBB", data, pos)
        term.setPaletteColor(2 ^ i, r / 255, g / 255, b / 255)
    end
end

--[[- Create's a new Buffer instance.

    Based on [sanjuuni/raw-player.lua](https://github.com/MCJack123/sanjuuni/blob/c64f8725a9f24dec656819923457717dfb964515/raw-player.lua)
    and [sanjuuni/websocket-player.lua](https://github.com/MCJack123/sanjuuni/blob/30dcabb4b56f1eb32c88e1bce384b0898367ebda/websocket-player.lua)
    @tparam Buffer buffer filled with frames
]]
local function play_vid(buffer, force_fps, string_unpack)
    if not string_unpack then
        string_unpack = string.unpack
    end

    if buffer:next() ~= "32Vid 1.1" then
        error("Unsupported file")
    end

    local fps = tonumber(buffer:next())
    if force_fps then
        fps = force_fps
    end

    -- Adjust buffer size
    buffer.size = math.ceil(fps) * 2

    local first, second = buffer:next(), buffer:next()

    if second == "" or second == nil then
        fps = 0
    end
    term.clear()

    local start = os.epoch("utc")
    local frame_count = 0
    local last_draw = 0
    while true do
        local frame
        if first then
            frame, first = first, nil
        elseif second then
            frame, second = second, nil
        else
            frame = buffer:next()
        end
        if frame == "" or frame == nil then
            break
        end
        if fps == 0 then
            draw_frame(frame, string_unpack)
            read()
            break
        end

        local due = (audio_start or start) + frame_count / fps * 1000
        frame_count = frame_count + 1
        local now = os.epoch("utc")
        if now < due then
            sleep((due - now) / 1000)
            now = os.epoch("utc")
        end
        -- Skip late frames to catch up, but never freeze the picture for long
        if now - due <= 100 or now - last_draw >= 500 then
            draw_frame(frame, string_unpack)
            last_draw = now
            sleep(0) -- let audio and buffering run
        end
    end
    reset_term()
end

--[[- Player with pause, seeking and 2x speed.

    Everything is addressed by position, so data is requested ahead of time
    (one request returns many frames) and the playback can jump anywhere.
]]
local AUDIO_BYTES_PER_SECOND = 6000 -- DFPWM, 48 kHz, 1 bit per sample
local AUDIO_CHUNK = 4096
local AUDIO_AHEAD = 8 -- chunks
local VIDEO_AHEAD = 3 -- seconds
local VIDEO_REQUEST = 12 -- frames
local SEEK_STEP = 10 -- seconds

local request_seq = 0

local function format_time(seconds)
    seconds = math.floor(seconds)
    return ("%d:%02d"):format(math.floor(seconds / 60), seconds % 60)
end

--- The video replaces the palette: pick its darkest and lightest colours for the controls
local function control_colors()
    local dark, light, darkest, lightest = "f", "0", math.huge, -1
    for i = 0, 15 do
        local r, g, b = term.getPaletteColour(2 ^ i)
        local value = r * 0.3 + g * 0.6 + b * 0.1
        if value < darkest then
            dark, darkest = hex[i], value
        end
        if value > lightest then
            light, lightest = hex[i], value
        end
    end
    return light, dark
end

--- Draws the control bar on the last line and returns its clickable areas
local function draw_controls(position, duration, paused, speed)
    local width, height = term.getSize()
    local light, dark = control_colors()
    local line, areas = "", {}

    local function button(label, command)
        areas[#areas + 1] = { from = #line + 1, to = #line + #label, command = command }
        line = line .. label .. " "
    end

    button("[<<]", "back")
    button(paused and "[ > ]" or "[ || ]", "toggle")
    button("[>>]", "forward")
    button(speed == 2 and "[2x]" or "[1x]", "speed")
    button("[X]", "stop")
    line = line .. format_time(position) .. "/" .. format_time(duration) .. " "

    local bar = width - #line
    if bar >= 5 then
        areas[#areas + 1] = { from = #line + 1, to = width, command = "seek" }
        local filled = math.floor(bar * math.min(position / math.max(duration, 1), 1) + 0.5)
        line = line .. ("="):rep(filled) .. ("-"):rep(bar - filled)
    end

    line = (line .. (" "):rep(width)):sub(1, width)
    term.setCursorPos(1, height)
    term.blit(line, light:rep(width), dark:rep(width))
    return areas
end

--- Waits until the user asks for something
local function wait_command(get_areas, keymap)
    local _, height = term.getSize()
    while true do
        local event, p1, p2, p3 = os.pullEvent()
        if event == "key" and keymap[p1] then
            return keymap[p1]
        end
        if (event == "mouse_click" or event == "monitor_touch") and p3 == height then
            for _, area in ipairs(get_areas()) do
                if p2 >= area.from and p2 <= area.to then
                    return area.command, (p2 - area.from) / (area.to - area.from + 1)
                end
            end
        end
    end
end

local function play_info(api, options, speed)
    local request = { action = "play_info", id = options.id, speed = speed }
    if options.width then
        request.width = options.width * 2
        request.height = options.height * 3
    end
    api:send(request)
    local info = api:receive("play_info")
    local audio_duration = info.audio_bytes / AUDIO_BYTES_PER_SECOND * speed
    if options.no_audio then
        info.audio_bytes = 0
    end
    info.fps = options.force_fps or info.fps
    info.duration = info.frames > 1 and info.frames / info.fps or audio_duration
    return info
end

--- Plays from state.position until the media ends or the user asks for something
local function play_from(api, options, state, info)
    local has_video = options.width ~= nil and info.frames > 0
    local has_audio = info.audio_bytes > 0
    local speed, paused = state.speed, state.paused
    local fps = info.fps

    request_seq = request_seq + 1
    local seq = request_seq

    local decode
    local first_chunk, chunk_count = 0, 0
    local origin = state.position
    if has_audio then
        chunk_count = math.ceil(info.audio_bytes / AUDIO_CHUNK)
        first_chunk = math.floor(origin / speed * AUDIO_BYTES_PER_SECOND / AUDIO_CHUNK)
        first_chunk = math.max(0, math.min(first_chunk, chunk_count - 1))
        origin = first_chunk * AUDIO_CHUNK / AUDIO_BYTES_PER_SECOND * speed
        decode = require("cc.audio.dfpwm").make_decoder()
        for i = 1, #options.speakers do
            local speaker = options.speakers[i].speaker
            if speaker.stop then
                speaker.stop()
            end
        end
    end

    -- Media time follows the audio once it has started
    local started, queued_until
    local function position()
        if not started then
            return origin
        end
        return origin + (os.epoch("utc") - started) / 1000 * speed
    end

    local frames, chunks = {}, {}
    local next_frame = has_video and math.floor(origin * fps + 0.5) or 0
    local next_chunk = first_chunk
    local frames_pending, chunks_pending = 0, 0
    local thinning = 1 -- only every n-th frame is requested on a slow connection
    local thinned = 0 -- when thinning last changed
    local last_message = os.epoch("utc")

    local function receive()
        while true do
            local event, _, message = os.pullEvent()
            if event == "websocket_closed" then
                error("Lost connection to server", 0)
            elseif event == "websocket_message" then
                local kind, message_seq, index, step, body = message:match("^([FA]) (%d+) (%d+) ?(%d*)\n()")
                if not kind then
                    local data = message:sub(1, 1) == "{" and textutils.unserialiseJSON(message)
                    if data and data.action == "error" then
                        error(data.message, 0)
                    end
                elseif tonumber(message_seq) == seq then
                    last_message = os.epoch("utc")
                    index = tonumber(index)
                    if kind == "F" then
                        for line in message:sub(body):gmatch("[^\n]+") do
                            frames[#frames + 1] = { index = index, data = line }
                            index = index + tonumber(step)
                            frames_pending = frames_pending - 1
                        end
                    else
                        chunks[#chunks + 1] = { index = index, data = message:sub(body) }
                        chunks_pending = chunks_pending - 1
                    end
                end
            end
        end
    end

    local function request()
        while true do
            -- Seconds of playback between now and the next frame to request
            local ahead = has_video and (next_frame / fps - position()) / speed
            if has_video and frames_pending < VIDEO_REQUEST and ahead < VIDEO_AHEAD then
                if started and os.epoch("utc") - thinned > 1000 then
                    if ahead < 0.7 then
                        -- The connection is too slow for every frame: show fewer, but in time
                        thinning, thinned = math.min(thinning + 1, 8), os.epoch("utc")
                        next_frame = math.floor((position() + 1.2 * speed) * fps)
                    elseif ahead > VIDEO_AHEAD / 2 and thinning > 1 then
                        thinning, thinned = thinning - 1, os.epoch("utc")
                    end
                end
                local step = speed * thinning
                local count = math.min(VIDEO_REQUEST, math.ceil((info.frames - next_frame) / step))
                if count > 0 then
                    api:send({
                        action = "stream_frames",
                        id = options.id,
                        width = options.width * 2,
                        height = options.height * 3,
                        seq = seq,
                        start = next_frame,
                        step = step,
                        count = count,
                    })
                    next_frame = next_frame + count * step
                    frames_pending = math.max(frames_pending, 0) + count
                    last_message = os.epoch("utc")
                end
            end
            while has_audio and next_chunk < chunk_count and chunks_pending + #chunks < AUDIO_AHEAD do
                api:send({ action = "get_audio", id = options.id, seq = seq, speed = speed, chunkindex = next_chunk })
                next_chunk = next_chunk + 1
                chunks_pending = chunks_pending + 1
                last_message = os.epoch("utc")
            end
            if (frames_pending > 0 or chunks_pending > 0) and os.epoch("utc") - last_message > 20000 then
                error("The server stopped answering", 0)
            end
            sleep(0.05)
        end
    end

    local function audio()
        if not has_audio or paused then
            while true do
                os.pullEvent("youcube:never")
            end
        end
        -- Start together with the picture
        while has_video and #frames == 0 and next_frame < info.frames do
            sleep(0.05)
        end
        while true do
            while #chunks == 0 do
                sleep(0.05)
            end
            local chunk = table.remove(chunks, 1)
            local samples = decode(chunk.data)
            local play = {}
            for i = 1, #options.speakers do
                local device = options.speakers[i]
                play[i] = function()
                    while not device.speaker.playAudio(samples, device.volume) do
                        os.pullEvent("speaker_audio_empty")
                    end
                end
            end
            parallel.waitForAll(table.unpack(play))

            local now = os.epoch("utc")
            if not started then
                started, queued_until = now, now
            elseif now > queued_until then -- the sound ran dry: the clock waits for it
                started = started + now - queued_until
                queued_until = now
            end
            queued_until = queued_until + #samples / 48

            if chunk.index >= chunk_count - 1 then
                while true do
                    os.pullEvent("youcube:never")
                end
            end
        end
    end

    local areas = {}
    local function screen()
        local shown = false
        while true do
            if not has_audio and not started and not paused and (#frames > 0 or not has_video) then
                started = os.epoch("utc")
            end
            local time = position()
            local delay = 0.05
            if has_video then
                -- Draw the newest frame that is due, drop the ones before it
                local target = math.floor(time * fps + 0.5)
                local frame
                while frames[1] and (frames[1].index <= target or not shown) do
                    frame = table.remove(frames, 1)
                    shown = true
                    if frame.index >= target then
                        break
                    end
                end
                if frame then
                    draw_frame(frame.data, options.string_unpack)
                end
                if started and frames[1] then
                    -- Wake up when the next frame is due (drawing takes time too)
                    delay = math.max(0, math.min(delay, (frames[1].index / fps - position()) / speed))
                end
            end
            areas = draw_controls(math.min(time, info.duration), info.duration, paused, speed)
            if not paused and time >= info.duration then
                return
            end
            sleep(delay)
        end
    end

    local command, fraction
    parallel.waitForAny(receive, request, audio, screen, function()
        command, fraction = wait_command(function()
            return areas
        end, options.keys)
    end)

    state.position = math.min(position(), info.duration)
    return command or "done", fraction
end

--- Plays the media with controls
-- @treturn string "done", "skip", "restart" or "stop"
local function play_media(api, options)
    local state = { position = 0, speed = 1, paused = false }
    local info = play_info(api, options, 1)

    local command, fraction
    repeat
        command, fraction = play_from(api, options, state, info)
        if command == "toggle" then
            state.paused = not state.paused
        elseif command == "back" then
            state.position = state.position - SEEK_STEP * state.speed
        elseif command == "forward" then
            state.position = state.position + SEEK_STEP * state.speed
        elseif command == "seek" then
            state.position = fraction * info.duration
        elseif command == "speed" then
            state.speed = 3 - state.speed
            term.setCursorPos(1, ({ term.getSize() })[2])
            term.clearLine()
            term.write("Changing speed ...")
            info = play_info(api, options, state.speed)
        end
        state.position = math.max(0, math.min(state.position, info.duration - 1))
    until command == "done" or command == "skip" or command == "restart" or command == "stop"

    for i = 1, #(options.speakers or {}) do
        local speaker = options.speakers[i].speaker
        if command ~= "done" and speaker.stop then
            speaker.stop()
        end
    end
    return command
end

return {
    --- "Metadata" - [YouCube API](https://commandcracker.github.io/YouCube/) Version
    _API_VERSION = "0.0.0-poc.1.0.0",
    --- "Metadata" - Library Version
    _VERSION = "0.0.0-poc.1.4.2",
    --- "Metadata" - Description
    _DESCRIPTION = "Library for accessing YouCub's API",
    --- "Metadata" - Homepage / Url
    _URL = "https://github.com/Commandcracker/YouCube",
    --- "Metadata" - License
    _LICENSE = "GPL-3.0",
    API = API,
    AudioDevice = AudioDevice,
    Speaker = Speaker,
    Tape = Tape,
    Base64 = Base64,
    Filler = Filler,
    AudioFiller = AudioFiller,
    VideoFiller = VideoFiller,
    Buffer = Buffer,
    play_vid = play_vid,
    play_media = play_media,
    reset_term = reset_term,
}
