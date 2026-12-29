-- regression.lua
--
-- Tests for errors in lunit corrected in release 0.8.3. Most of them are
-- about the output and the exit code of a whole test run, so each script runs
-- in a Lua process of its own.
--
--   lua regression.lua
--
-- The exit code is 0 if all checks have passed.

local interpreter = arg[-1] or "lua"
local isWindows = package.config:sub(1, 1) == "\\"

local function readFile(name)
   local file = assert(io.open(name, "rb"))
   local text = file:read "*a"
   file:close()
   return (text:gsub("\r\n", "\n"))
end

-- Runs a script. Returns whether its exit code is 0, its output, and its name
-- as it appears in messages.
local function run(script, options)
   local name, output = os.tmpname(), os.tmpname()
   local file = assert(io.open(name, "wb"))
   file:write(script)
   file:close()
   local command = ('"%s" "%s" %s >"%s" 2>&1'):format(interpreter, name,
      options or "", output)
   -- cmd.exe removes the first and the last quotation mark
   if isWindows then command = '"' .. command .. '"' end
   local status = os.execute(command)
   local text = readFile(output)
   os.remove(name)
   os.remove(output)
   return status == true or status == 0, text, name:match "[^/\\]+$"
end

local function countLines(text)
   return select(2, text:gsub("\n", ""))
end

local function contains(text, part)
   if not text:find(part, 1, true) then
      local shown = #text > 1500 and text:sub(1, 1500) .. "..." or text
      error(("%q is missing in the output:\n%s"):format(part, shown), 0)
   end
end

local checks = {}

local function check(name, func)
   checks[#checks + 1] = { name = name, func = func }
end

check("testcases with the same name keep all tests", function()
   local ways = { "lunit.TEST_CASE 'same'" }
   if _VERSION ~= "Lua 5.1" then        -- there _ENV has no effect
      ways[2] = "lunit.module('same', 'seeall')"
   end
   for _, way in ipairs(ways) do
      local script = [[
         local lunit = require "lunitx"
         do
            local _ENV = NEW
            function test_first() assert_equal(1, 2, "first") end
         end
         do
            local _ENV = NEW
            function test_second() assert_true(true) end
         end
      ]]
      local ok, text = run((script:gsub("NEW", way)))
      contains(text, "2 tests in 1 testcases")
      contains(text, "(1 passed, 1 failed, 0 errors, 0 skipped)")
      assert(not ok, "the exit code is 0 although a test has failed")
   end
end)

check("traceback of a deep recursion is short", function()
   local ok, text = run [[
      local lunit = require "lunitx"
      local _ENV = lunit.TEST_CASE "deep"
      local function recurse(n)
         if n == 0 then error "bottom" end
         return 1 + recurse(n - 1)
      end
      function test_deep() recurse(15000) end
   ]]
   contains(text, "(0 passed, 0 failed, 1 errors, 0 skipped)")
   contains(text, "bottom")
   local lines = countLines(text)
   assert(lines < 50, "the output has " .. lines .. " lines")
   contains(text, "(skipping 14")
   assert(not ok, "the exit code is 0 although a test has failed")
   -- Only now, because this one takes many minutes if the check above fails.
   local start = os.time()
   ok, text = run [[
      local lunit = require "lunitx"
      local _ENV = lunit.TEST_CASE "endless"
      local function recurse() return 1 + recurse() end
      function test_endless() recurse() end
   ]]
   contains(text, "(0 passed, 0 failed, 1 errors, 0 skipped)")
   contains(text, "stack overflow")
   assert(os.difftime(os.time(), start) < 30, "the test took too long")
end)

check("a short traceback is complete", function()
   local _, text = run [[
      local lunit = require "lunitx"
      local _ENV = lunit.TEST_CASE "short"
      local function recurse(n)
         if n == 0 then error "bottom" end
         return 1 + recurse(n - 1)
      end
      function test_short() recurse(3) end
   ]]
   local _, count = text:gsub("\t[^\n]*:5: in ", "")
   assert(count == 3, count .. " instead of 3 levels of the recursion")
   assert(not text:find("skipping", 1, true), "levels are missing")
end)

check("--help shows the options", function()
   local ok, text = run([[
      local lunit = require "lunitx"
      local _ENV = lunit.TEST_CASE "help"
      function test_help() fail() end
   ]], "--help")
   contains(text, "--loadonly")
   assert(ok, "the exit code is not 0")
end)

check("line of a failed assertion", function()
   local script = [[
      local lunit = require "lunitx"
      local _ENV = lunit.TEST_CASE "place"
      function test_plain()
         assert_equal(1, 2, "plain")
      end
      function test_tail()
         return assert_equal(1, 2, "tail")
      end
      function test_coroutine()
         coroutine.wrap(function()
            assert_equal(1, 2, "coroutine")
         end)()
      end
      function test_skip()
         coroutine.wrap(function()
            skip("skipped")
         end)()
      end
      local function helper()
         assert_equal(1, 2, "helper")
      end
      function test_helper()
         helper()
      end
   ]]
   local _, text, name = run(script)
   contains(text, name .. ":4: plain\n")
   contains(text, name .. ":6: tail\n")
   contains(text, name .. ":11: coroutine\n")
   contains(text, name .. ":16: skipped\n")
   contains(text, name .. ":20: helper\n")
end)

check("message of an assertion inside assert_pass()", function()
   local _, text, name = run [[
      local lunit = require "lunitx"
      local _ENV = lunit.TEST_CASE "nested"
      function test_pass()
         assert_pass(function() assert_equal(1, 2, "inner") end)
      end
      function test_match()
         assert_error_match("x", function() assert_equal(3, 4) end)
      end
   ]]
   contains(text, name .. ":4: expected 1 but was 2: inner'")
   contains(text, name .. ":7: expected 3 but was 4]")
end)

local failed = 0
for _, item in ipairs(checks) do
   local ok, message = pcall(item.func)
   print((ok and "ok      " or "FAILED  ") .. item.name)
   if not ok then
      failed = failed + 1
      print("        " .. tostring(message):gsub("\n", "\n        "))
   end
end
print(("\n%d checks, %d failed"):format(#checks, failed))
os.exit(failed == 0 and 0 or 1)
