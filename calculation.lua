-- Pure haste and Dual Wield arithmetic. Haste inputs use /1024 potency values,
-- except for the explicit equipment-haste percentage.
local calculation = {}

local DENOMINATOR = 1024
local MAX_CATEGORY_FRACTION = 1024

calculation.caps = {
  total = {percent=80, fraction=820},
  ma = {percent=43.75, fraction=448},
  ja = {percent=25, fraction=256},
  eq = {percent=25, fraction=256},
  debuff = {percent=100, fraction=1024},
}

local function percent(fraction)
  return fraction / DENOMINATOR * 100
end

local function category(fraction, cap)
  local uncapped_fraction = math.min(fraction or 0, MAX_CATEGORY_FRACTION)
  local uncapped_percent = percent(uncapped_fraction)
  local actual_fraction = math.min(uncapped_fraction, cap.fraction)

  return {
    actual = {
      percent = math.min(uncapped_percent, cap.percent),
      fraction = actual_fraction,
    },
    uncapped = {
      percent = uncapped_percent,
      fraction = uncapped_fraction,
    },
  }
end

function calculation.equipment_haste_fraction(value)
  if type(value) ~= 'number' or value ~= value
      or value == math.huge or value == -math.huge
      or value < 0 or value > calculation.caps.eq.percent then
    return nil, 'equipment haste must be a number from 0 through 25'
  end

  return math.floor(value / 100 * DENOMINATOR)
end

function calculation.resolve_equipment_haste_percent(
    fallback, job_overrides, main_job)
  if type(job_overrides) ~= 'table' then
    return nil, 'equipment haste job overrides must be a table'
  end

  local job = type(main_job) == 'string' and main_job:upper() or nil
  local value = job and job_overrides[job] or nil
  if value == nil and job then
    value = job_overrides[job:lower()]
  end
  local source = value ~= nil and 'job' or 'default'
  if value == nil then
    value = fallback
  end

  local _, err = calculation.equipment_haste_fraction(value)
  if err then
    return nil, err
  end

  return value, source
end

function calculation.calculate(input)
  input = input or {}

  local equipment_haste, err =
      calculation.equipment_haste_fraction(input.equipment_haste_percent)
  if not equipment_haste then
    return nil, err
  end

  local haste = {
    ma = category(input.magic_haste or 0, calculation.caps.ma),
    ja = category(input.job_ability_haste or 0, calculation.caps.ja),
    eq = category(equipment_haste, calculation.caps.eq),
    debuff = category(input.debuff or 0, calculation.caps.debuff),
  }

  local magic_total = math.min(
      haste.ma.uncapped.fraction - haste.debuff.uncapped.fraction,
      calculation.caps.ma.fraction)
  local total_uncapped = magic_total
      + haste.ja.actual.fraction
      + haste.eq.actual.fraction
  local total_actual = math.min(total_uncapped, calculation.caps.total.fraction)

  haste.total = {
    actual = {
      percent = math.min(percent(total_uncapped), calculation.caps.total.percent),
      fraction = total_actual,
    },
    uncapped = {
      percent = percent(total_uncapped),
      fraction = total_uncapped,
    },
  }

  local dual_wield = {
    traits = input.dual_wield_traits or 0,
  }
  if dual_wield.traits == 0 then
    dual_wield.total_needed = -1
    dual_wield.actual_needed = -1
  else
    dual_wield.total_needed = math.max(math.ceil(
        (1 - (0.2 / ((DENOMINATOR - total_actual) / DENOMINATOR))) * 100), 0)
    dual_wield.actual_needed =
        math.max(dual_wield.total_needed - dual_wield.traits, 0)
  end

  return {
    haste = haste,
    dual_wield = dual_wield,
  }
end

return calculation
