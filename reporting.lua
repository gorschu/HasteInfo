-------------------------------------------------------------------------------
-- Reporting functions
-------------------------------------------------------------------------------

local last_shadow_signature

local function shadow_signature(equipment_haste, equipment_haste_source)
  return table.concat({
    player.main_job,
    equipment_haste,
    equipment_haste_source,
    stats.haste.ma.uncapped.fraction,
    stats.haste.ma.actual.fraction,
    stats.haste.ja.uncapped.fraction,
    stats.haste.ja.actual.fraction,
    stats.haste.debuff.uncapped.fraction,
    stats.haste.debuff.actual.fraction,
    stats.haste.total.uncapped.fraction,
    stats.haste.total.actual.fraction,
    stats.dual_wield.traits,
    stats.dual_wield.total_needed,
    stats.dual_wield.actual_needed,
  }, '|')
end

local function shadow_snapshot(equipment_haste, equipment_haste_source)
  return string.format(
      '{"schema":"hasteinfo.shadow.v1","timestamp":"%s",'
      ..'"character":"%s","job":"%s",'
      ..'"equipment_haste":{"fraction":%d,"source":"%s"},'
      ..'"haste":{"magic":{"uncapped":%d,"actual":%d},'
      ..'"job_ability":{"uncapped":%d,"actual":%d},'
      ..'"debuff":{"uncapped":%d,"actual":%d},'
      ..'"total":{"uncapped":%d,"actual":%d}},'
      ..'"dual_wield":{"traits":%d,"total_needed":%d,"actual_needed":%d}}',
      os.date('!%Y-%m-%dT%H:%M:%SZ'),
      player.name,
      player.main_job,
      equipment_haste,
      equipment_haste_source,
      stats.haste.ma.uncapped.fraction,
      stats.haste.ma.actual.fraction,
      stats.haste.ja.uncapped.fraction,
      stats.haste.ja.actual.fraction,
      stats.haste.debuff.uncapped.fraction,
      stats.haste.debuff.actual.fraction,
      stats.haste.total.uncapped.fraction,
      stats.haste.total.actual.fraction,
      stats.dual_wield.traits,
      stats.dual_wield.total_needed,
      stats.dual_wield.actual_needed)
end

local function log_shadow_snapshot(force_update)
  local equipment_haste_percent, equipment_haste_source =
      get_assumed_equipment_haste_percent()
  local equipment_haste =
      haste_calculator.equipment_haste_fraction(equipment_haste_percent)
  local signature =
      shadow_signature(equipment_haste, equipment_haste_source)
  if not force_update and signature == last_shadow_signature then
    return
  end
  last_shadow_signature = signature

  local filename = windower.addon_path..'logs/'..player.name
      ..'-shadow-'..os.date('%Y%m%d')..'.jsonl'
  local file, err = io.open(filename, 'a')
  if not file then
    log('Unable to write shadow snapshot: '..tostring(err))
    return
  end
  file:write(shadow_snapshot(equipment_haste, equipment_haste_source)..'\n')
  file:close()
end

-- Report latest stats
function report(skip_recalculate_stats, force_update)
  if reports_paused then return end

  local old_dw_needed = stats.dual_wield.actual_needed
  if not skip_recalculate_stats then
    calculate_stats()
  end

  -- Update UI
  update_ui_text()

  -- Publish the report through the configured output.
  local dw_needed = stats.dual_wield.actual_needed
  if settings.output_mode == 'gearswap'
      and ((old_dw_needed ~= dw_needed) or force_update) then
    windower.send_command('gs c hasteinfo '..dw_needed)
  elseif settings.output_mode == 'shadow' then
    log_shadow_snapshot(force_update)
  end
end

-- Calculate haste and dual wield stats
function calculate_stats()
  local me = get_member(player.id, player.name, true)
  if not me then return end
  
  -- Reset stats
  old_dw_stats = table.copy(stats['dual_wield'], true)
  stats['haste'] = table.copy(default_stats['haste'], true)
  stats['dual_wield'] = old_dw_stats

  -- Sum potency of all effects by category (ma, ja, debuff) in uncapped summation
  for effect in me.haste_effects:it() do
    if effect.potency > 1024 then
      log('Buff exceeds max potency '..inspect(effect, {depth=3}))
    end
    -- Add potency to stats
    stats['haste'][effect.haste_category]['uncapped']['fraction'] = stats['haste'][effect.haste_category]['uncapped']['fraction'] + effect.potency
  end
  
  -- Add Geomancy potency to ma category
  local geomancy_effect = get_geomancy_effect(me)
  if geomancy_effect then
    if geomancy_effect.potency > 1024 then
      log('GEO buff exceeds max potency '..inspect(geomancy_effect, {depth=3}))
    end
    stats['haste']['ma']['uncapped']['fraction'] = stats['haste']['ma']['uncapped']['fraction'] + geomancy_effect.potency
  end

  -- Add songs potency to ma category
  for song in me.songs:it() do
    -- Calculate final potency after multipliers
    local multiplier = total_multiplier(song.multipliers, SONG_JA_MULTIPLIER_MAX)
    local potency = math.floor(song.potency * multiplier)
    if potency > 1024 then
      log('BRD buff exceeds max potency '..inspect(song, {depth=3})..' | multiplier: '..multiplier..' | potency: '..potency)
    end
    -- Add potency to stats
    stats['haste']['ma']['uncapped']['fraction'] = stats['haste']['ma']['uncapped']['fraction'] + potency
  end

  -- Add samba potency to ja category
  if not is_samba_expired(me) then
    if me.samba.potency > 1024 then
      log('DNC buff exceeds max potency '..inspect(me.samba, {depth=3}))
    end
    -- Add potency to stats
    stats['haste']['ja']['uncapped']['fraction'] = stats['haste']['ja']['uncapped']['fraction'] + me.samba.potency
  end

  local equipment_haste_percent = get_assumed_equipment_haste_percent()
  local result, err = haste_calculator.calculate({
    equipment_haste_percent = equipment_haste_percent,
    magic_haste = stats.haste.ma.uncapped.fraction,
    job_ability_haste = stats.haste.ja.uncapped.fraction,
    debuff = stats.haste.debuff.uncapped.fraction,
    dual_wield_traits = stats.dual_wield.traits,
  })
  if not result then
    log('Unable to calculate haste: '..err)
    return
  end

  stats.haste = result.haste
  stats.dual_wield = result.dual_wield
end

function read_dw_traits(dontReport)
  local me = get_member(player.id, player.name, true)
  if not me then return end
  local dw_tier = 0
  dw_tier = math.max(dw_tier, get_dw_tier_for_job(me, true))
  dw_tier = math.max(dw_tier, get_dw_tier_for_job(me, false))
  
  stats.dual_wield.traits = dw_tiers[dw_tier]

  -- Publish new stats
  if not dontReport then
    report()
  end
end

function get_dw_tier_for_job(member, is_main)
  if not member or member.id ~= player.id then return 0 end

  local job = is_main and player.main_job or player.sub_job
  local job_lv = is_main and player.main_job_level or player.sub_job_level
  if not job or not job_lv then return 0 end

  -- Determine DW tier
  local dw_tier
  if S{'NIN', 'DNC', 'THF'}:contains(job) then
    -- Determine dual wield based on job, level, and job points
    local dw_table = dw_jobs[job]
    -- Determine if job point gift tier applies
    local jp_spent = is_main and player.job_points[job:lower()].jp_spent or 0
    for k,entry in ipairs(dw_table) do
      if job_lv >= entry.lv and jp_spent >= entry.jp_spent then
        dw_tier = entry.tier
      else
        break
      end
    end
    dw_tier = dw_tier or 0
  elseif is_main and job == 'BLU' then -- Subjob BLU cannot access any spells that would grant DW trait
    local jp_spent = player.job_points[job:lower()].jp_spent or 0
    -- Determine dual wield based on equipped BLU spells
    local spell_ids = is_main and windower.ffxi.get_mjob_data().spells or windower.ffxi.get_sjob_data().spells or {}
    local trait_points = 0
    for k,spell_id in ipairs(spell_ids) do
      -- Check if equipped spell is a dw spell
      local dw_spell = dw_blu_spells[spell_id]
      if dw_spell then
        trait_points = trait_points + dw_spell.trait_points
      end
    end
    dw_tier = math.floor(trait_points / 8)
    if jp_spent >= 1200 then
      dw_tier = dw_tier + 2
    elseif jp_spent >= 100 then
      dw_tier = dw_tier + 1
    end
  else
    dw_tier = 0
  end
  return dw_tier
end
