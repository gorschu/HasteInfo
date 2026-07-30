package.path = './?.lua;'..package.path

local calculation = require('calculation')

local test_count = 0

local function assert_equal(actual, expected, label)
  test_count = test_count + 1
  if actual ~= expected then
    error(('%s: expected %s, got %s'):format(
        label, tostring(expected), tostring(actual)), 2)
  end
end

local function calculate(overrides)
  local input = {
    equipment_haste_percent = 25,
    magic_haste = 0,
    job_ability_haste = 0,
    debuff = 0,
    dual_wield_traits = 15,
  }
  for key, value in pairs(overrides or {}) do
    input[key] = value
  end

  local result, err = calculation.calculate(input)
  if not result then
    error(err, 2)
  end
  return result
end

assert_equal(calculation.equipment_haste_fraction(25), 256,
    '25 percent equipment haste reaches the category cap')
assert_equal(calculation.equipment_haste_fraction(24), 245,
    'equipment haste percentages use the established /1024 conversion')
assert_equal(calculation.equipment_haste_fraction(22.65625), 232,
    'decimal equipment haste can express an exact /1024 assumption')

local invalid, invalid_err = calculation.equipment_haste_fraction(26)
assert_equal(invalid, nil, 'equipment haste above the cap is rejected')
assert_equal(invalid_err, 'equipment haste must be a number from 0 through 25',
    'invalid equipment haste includes a useful error')

local resolved, source =
    calculation.resolve_equipment_haste_percent(25, {COR=23}, 'COR')
assert_equal(resolved, 23, 'current main job equipment haste is selected')
assert_equal(source, 'job', 'job override source is reported')

resolved, source =
    calculation.resolve_equipment_haste_percent(25, {COR=23}, 'RDM')
assert_equal(resolved, 25, 'jobs without an override use the fallback')
assert_equal(source, 'default', 'fallback source is reported')

resolved, source =
    calculation.resolve_equipment_haste_percent(25, {COR=23}, 'cor')
assert_equal(resolved, 23, 'main job lookup is case insensitive')

resolved, source =
    calculation.resolve_equipment_haste_percent(25, {cor=22}, 'COR')
assert_equal(resolved, 22, 'human-edited lowercase job keys are supported')

local invalid_policy, policy_err =
    calculation.resolve_equipment_haste_percent(25, 'COR=23', 'COR')
assert_equal(invalid_policy, nil, 'non-table job overrides are rejected')
assert_equal(policy_err, 'equipment haste job overrides must be a table',
    'invalid override configuration includes a useful error')

local result = calculate()
assert_equal(result.haste.total.actual.fraction, 256,
    'equipment haste contributes to total haste')
assert_equal(result.dual_wield.total_needed, 74,
    'equipment haste only dual wield requirement')
assert_equal(result.dual_wield.actual_needed, 59,
    'dual wield traits are subtracted from the requirement')

result = calculate({magic_haste=307})
assert_equal(result.haste.total.actual.fraction, 563,
    'Haste II combines with equipment haste')
assert_equal(result.dual_wield.total_needed, 56,
    'Haste II dual wield requirement')

result = calculate({equipment_haste_percent=24, magic_haste=307})
assert_equal(result.haste.eq.actual.fraction, 245,
    'configured equipment haste is used')
assert_equal(result.dual_wield.total_needed, 57,
    'lower equipment haste changes the dual wield requirement')

result = calculate({magic_haste=900, job_ability_haste=400})
assert_equal(result.haste.ma.actual.fraction, 448,
    'magic haste category is capped')
assert_equal(result.haste.ja.actual.fraction, 256,
    'job ability haste category is capped')
assert_equal(result.haste.total.actual.fraction, 820,
    'total haste is capped')
assert_equal(result.dual_wield.total_needed, 0,
    'haste-capped dual wield requirement')

result = calculate({magic_haste=600, debuff=200})
assert_equal(result.haste.total.actual.fraction, 656,
    'debuffs reduce magic haste before its category cap')

result = calculate({dual_wield_traits=0})
assert_equal(result.dual_wield.total_needed, -1,
    'no dual wield capability has no requirement')
assert_equal(result.dual_wield.actual_needed, -1,
    'no dual wield capability has no gear target')

local sent_commands = {}
local shadow_lines = {}
local real_io_open = io.open

settings = {output_mode='shadow'}
stats = calculate({magic_haste=307})
player = {name='Test', main_job='COR'}
reports_paused = false
haste_calculator = calculation
windower = {
  addon_path = '/unused/',
  send_command = function(command)
    sent_commands[#sent_commands + 1] = command
  end,
}
function update_ui_text() end
function get_assumed_equipment_haste_percent()
  return 25, 'default'
end
function log(message)
  error(message, 2)
end
io.open = function()
  return {
    write = function(_, value)
      shadow_lines[#shadow_lines + 1] = value
    end,
    close = function() end,
  }
end

dofile('reporting.lua')
report(true, true)
assert_equal(#sent_commands, 0,
    'shadow output does not send a GearSwap command')
assert_equal(#shadow_lines, 1,
    'shadow output writes a comparison snapshot')
assert_equal(shadow_lines[1]:match('"schema":"([^"]+)"'),
    'hasteinfo.shadow.v1', 'shadow snapshot has a versioned schema')

settings.output_mode = 'gearswap'
report(true, true)
assert_equal(sent_commands[1], 'gs c hasteinfo 41',
    'GearSwap output preserves the existing command contract')
assert_equal(#shadow_lines, 1,
    'GearSwap output does not write a shadow snapshot')

io.open = real_io_open

print(('ok - %d assertions'):format(test_count))
