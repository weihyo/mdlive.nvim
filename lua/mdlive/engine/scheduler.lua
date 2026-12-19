-- Trailing-edge debounce scheduler with generation cancellation (never drops the final edit).
local Scheduler = {}
Scheduler.__index = Scheduler

---@return table
function Scheduler.new()
    return setmetatable({
        timer = assert(vim.uv.new_timer()),
        gen = 0,
        closed = false,
    }, Scheduler)
end

---@return integer
function Scheduler:generation()
    return self.gen
end

function Scheduler:cancel()
    self.gen = self.gen + 1
    if not self.closed and self.timer:is_active() then
        self.timer:stop()
    end
end

---Schedule a trailing-edge callback. Repeated calls reset the timer so the final state always runs.
---@param delay_ms integer
---@param callback fun(gen: integer)
function Scheduler:schedule(delay_ms, callback)
    if self.closed then
        return
    end
    self.gen = self.gen + 1
    local gen = self.gen
    if self.timer:is_active() then
        self.timer:stop()
    end
    if delay_ms <= 0 then
        vim.schedule(function()
            if not self.closed and self.gen == gen then
                callback(gen)
            end
        end)
        return
    end
    self.timer:start(delay_ms, 0, function()
        vim.schedule(function()
            if not self.closed and self.gen == gen then
                callback(gen)
            end
        end)
    end)
end

---Cancel pending debounced work and run immediately.
---@param callback fun(gen: integer)
function Scheduler:run_now(callback)
    if self.closed then
        return
    end
    self:cancel()
    callback(self.gen)
end

function Scheduler:close()
    if self.closed then
        return
    end
    self.closed = true
    self.gen = self.gen + 1
    if self.timer:is_active() then
        self.timer:stop()
    end
    if not self.timer:is_closing() then
        self.timer:close()
    end
end

return Scheduler
