-- "Suggest a move": in 1-player mode, on the human's turn, the engine's Hard
-- search marks the cell a legal drop for the human's side lands on, without
-- playing it. It is never offered when the game is over, against a second
-- human, or on the AI's turn, and a new game or a drop clears it, even one
-- still being worked out.
local DIR = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"
package.path = DIR .. "?.lua;" .. package.path

describe("Connect Four suggest a move", function()
    local saved = {}
    local Screen, Board

    -- Every other module is a stub: any field is another stub, and calling
    -- one returns its last argument, so Class:extend{} returns its table
    -- and _("x") returns "x".
    local function stub()
        return setmetatable({}, {
            __index = function(t, k) local s = stub(); rawset(t, k, s); return s end,
            __call  = function(_, a, b) if b ~= nil then return b end return a end,
        })
    end
    local function stubSearcher(name)
        return function() return stub() end, name
    end

    setup(function()
        for k, v in pairs(package.loaded) do saved[k] = v end
        for _, name in ipairs{ "screen_base", "menu_helper", "i18n", "grid_widget_base",
                                "ui/uimanager" } do
            package.loaded[name] = stub()
        end
        local searchers = package.searchers or package.loaders
        searchers[#searchers + 1] = stubSearcher
        Screen = dofile(DIR .. "screen.lua")
        Board = package.loaded[DIR .. "board"]
    end)

    teardown(function()
        local searchers = package.searchers or package.loaders
        for i = #searchers, 1, -1 do
            if searchers[i] == stubSearcher then table.remove(searchers, i) end
        end
        for k in pairs(package.loaded) do
            if saved[k] == nil then package.loaded[k] = nil end
        end
        for k, v in pairs(saved) do package.loaded[k] = v end
    end)

    -- A screen on a fresh game (methods it does not define do nothing);
    -- deferred actions queue up in `pending` until run by hand, and
    -- cancelScheduled drops them as ScreenBase does.
    local function newScreen(settings)
        settings = settings or {}
        local scr
        scr = setmetatable({
            plugin = {
                getSetting  = function(_, k, d) if settings[k] == nil then return d end return settings[k] end,
                saveSetting = function(_, k, v) settings[k] = v end,
                saveState   = function() end,
            },
            board_widget = { refresh = function() end },
            pending      = {},
            schedule     = function(self, _, fn) self.pending[#self.pending + 1] = fn end,
            cancelScheduled = function(self) self.pending = {} end,
            buildLayout  = function(self) self.board_widget = { refresh = function() end,
                                                                  suggestion = self.suggestion } end,
            status       = nil,
            updateStatus = function(self, msg)
                if not msg and self.suggestion then msg = "Suggested move highlighted" end
                self.status = msg
            end,
        }, { __index = function(_, k)
            if Screen[k] ~= nil then return Screen[k] end
            -- Plain fields the screen keeps; anything else is a method that does nothing.
            if k == "suggestion" or k == "_suggest_seq" or k == "action_buttons" then return nil end
            return function() end
        end })
        scr.board = Board:new()
        scr.board:reset()
        return scr
    end

    local function runPending(scr)
        local list = scr.pending
        scr.pending = {}
        for _, fn in ipairs(list) do fn() end
    end

    it("marks where a legal drop for the human lands and does not play it", function()
        for _, num in ipairs{ 1, 2 } do
            local scr = newScreen{ player_num = num }
            if num == 2 then scr.board:dropPiece(4) end   -- the AI opens
            assert.equals(num, scr.board.turn)
            local before = scr.board:serialize()
            scr:onSuggest()
            assert.equals("Thinking…", scr.status)
            assert.is_nil(scr.suggestion)
            runPending(scr)
            local m = scr.suggestion
            assert.is_table(m)
            assert.equals(0, scr.board.grid[m.r][m.c])
            assert.is_true(m.r == 6 or scr.board.grid[m.r + 1][m.c] ~= 0)
            assert.same(m, scr.board_widget.suggestion)
            assert.same(before, scr.board:serialize())
            assert.equals("Suggested move highlighted", scr.status)
        end
    end)

    it("takes the human's immediate win", function()
        local scr = newScreen()
        -- Yellow (human) 1,2,3 on the bottom row, Red on top of them.
        for _, c in ipairs{ 1, 1, 2, 2, 3, 3 } do scr.board:dropPiece(c) end
        assert.equals(1, scr.board.turn)
        scr:onSuggest()
        runPending(scr)
        assert.same({ r = 6, c = 4 }, scr.suggestion)
    end)

    it("is not offered when the game is over, against a human, or on the AI's turn", function()
        local scr = newScreen{ players = 2 }
        assert.is_false(scr:canSuggest())
        scr:onSuggest()
        assert.equals(0, #scr.pending)

        scr = newScreen{ player_num = 2 }  -- Yellow, the AI, opens
        assert.is_false(scr:canSuggest())

        scr = newScreen()
        scr.board.status = "draw"
        assert.is_false(scr:canSuggest())
        scr:onSuggest()
        assert.equals(0, #scr.pending)
    end)

    it("is dropped by a new game, even while being worked out", function()
        local scr = newScreen()
        scr:onSuggest()
        local stale = scr.pending[1]
        scr:onNewGame()
        assert.equals(0, #scr.pending)
        stale()   -- an action that ran anyway must not mark the new game
        assert.is_nil(scr.suggestion)

        scr:onSuggest()
        runPending(scr)
        assert.is_table(scr.suggestion)
        scr:onNewGame()
        assert.is_nil(scr.suggestion)
        assert.is_nil(scr.board_widget.suggestion)
    end)

    it("is cleared by a drop, and kept by a tap on a full column", function()
        local scr = newScreen{ players = 1 }
        for _ = 1, 6 do scr.board:dropPiece(1) end   -- column 1 full, Yellow to play
        scr:onSuggest()
        runPending(scr)
        local m = scr.suggestion
        assert.is_table(m)
        scr:onColumnTap(1)
        assert.same(m, scr.suggestion)
        scr:onColumnTap(m.c)
        assert.is_nil(scr.suggestion)
        assert.is_nil(scr.board_widget.suggestion)
    end)

    it("is cleared when switching to two players", function()
        local scr = newScreen()
        scr:onSuggest()
        runPending(scr)
        assert.is_table(scr.suggestion)
        local MenuHelper = package.loaded["menu_helper"]
        local picker
        MenuHelper.openPickerMenu = function(opts) picker = opts end
        scr:openPlayersMenu()
        picker.on_select(2)
        assert.is_nil(scr.suggestion)
    end)
end)
