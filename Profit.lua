local addonName, addon = ...
local api = Auctionator.API.v1

local function reagentPrice(itemID)
    if not itemID or itemID <= 0 then return end
    local vendor = api.GetVendorPriceByItemID(addonName, itemID)
    local auction = api.GetAuctionPriceByItemID(addonName, itemID)
    if vendor and vendor > 0 and auction and auction > 0 then return math.min(vendor, auction) end
    if vendor and vendor > 0 then return vendor end
    if auction and auction > 0 then return auction end
end

local function schematicCost(slots)
    local total = 0
    for _, slot in ipairs(slots) do
        if slot.reagentType == Enum.CraftingReagentType.Basic then
            local cheapest
            for _, reagent in ipairs(slot.reagents) do
                local price = reagentPrice(reagent.itemID)
                if price and (not cheapest or price < cheapest) then cheapest = price end
            end
            if not cheapest then return end
            total = total + cheapest * slot.quantityRequired
        end
    end
    return total
end

local function atlasCost(record)
    if not record or not record[6] or not record[7] or #record[6] == 0 then return end
    local total = 0
    for index, itemID in ipairs(record[6]) do
        local price = reagentPrice(itemID)
        local count = record[7][index]
        if not price or not count then return end
        total = total + price * count
    end
    return total
end

local function addEstimate(tooltip, spellID, recipe)
    local profession = AtlasLoot and AtlasLoot.Data and AtlasLoot.Data.Profession
    local record = profession and profession.GetProfessionData(spellID)
    local schematic = C_TradeSkillUI.GetRecipeSchematic(spellID, false)
    local slots = schematic and schematic.reagentSlotSchematics
    local cost
    if slots and #slots > 0 then
        cost = schematicCost(slots)
    else
        cost = atlasCost(record)
    end

    local output = schematic and schematic.outputItemID
    if not output or output <= 0 then output = (recipe and recipe.creates) or (record and record[1]) end
    local count = schematic and schematic.quantityMin
    if not count or count < 1 then count = (recipe and recipe.count) or (record and record[8]) or 1 end
    if type(count) == "table" then count = count[1] or 1 end
    local info = C_TradeSkillUI.GetRecipeInfo(spellID)
    if (info and info.isEnchantingRecipe) or not output or output <= 0 then
        local crafting = Auctionator.CraftingInfo
        local scroll = crafting and crafting.EnchantSpellsToItems and crafting.EnchantSpellsToItems[spellID]
        if scroll then
            output = scroll[1]
            local vellum = reagentPrice(Auctionator.Constants.EnchantingVellumID)
            cost = cost and vellum and cost + vellum
        end
    end

    tooltip:AddDoubleLine("Crafting cost", cost and GetMoneyString(cost, true) or "Materials unpriced", 1, .82, 0, 1, 1, 1)
    if output and output > 0 then
        local bindType = select(14, C_Item.GetItemInfo(output))
        if bindType == Enum.ItemBind.OnAcquire then return end
        if bindType == nil then
            -- Show cost immediately and refresh the same hover once the output is cached.
            local hover = tooltip.info or tooltip.processingInfo
            if hover and tooltip.RebuildFromTooltipInfo and not C_Item.IsItemDataCachedByID(output) then
                Item:CreateFromItemID(output):ContinueOnItemLoad(function()
                    if tooltip:IsShown() and tooltip.info == hover then
                        tooltip:RebuildFromTooltipInfo()
                    end
                end)
            end
            return
        end
    end
    local price = output and output > 0 and api.GetAuctionPriceByItemID(addonName, output)
    if not cost or not price or price <= 0 or count <= 0 then
        tooltip:AddDoubleLine("Profit per craft", cost and "No sale price" or "Unknown", 1, .82, 0, .7, .7, .7)
        return
    end
    local profit = math.floor(price * count * Auctionator.Constants.AfterAHCut + 0.000001) - cost
    local money = GetMoneyString(math.abs(profit), true)
    tooltip:AddDoubleLine("Profit per craft", profit < 0 and "-" .. money or money,
        1, .82, 0, profit < 0 and 1 or .4, profit < 0 and .35 or 1, .4)
end

TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Spell, function(tooltip, data)
    if tooltip ~= GameTooltip then return end
    local owner = tooltip:GetOwner()
    local row = owner and owner.data
    local recipe = type(row) == "table" and row.recipe
    if type(recipe) == "table" and recipe.spell == data.id and not recipe.rank then
        addEstimate(tooltip, data.id, recipe)
    end
end)

local function tooltipItemID(tooltip, data)
    -- Recipe tooltips can contain the crafted item's ID. The getter identifies
    -- the item actually hovered, even when the recipe preview is expanded.
    local info = tooltip.processingInfo or tooltip.info
    if info and info.excludeLines then return end
    local args = info and info.getterArgs
    if args then
        local getter = info.getterName
        if getter == "GetItemKey" or getter == "GetItemByID" then
            return args[1]
        elseif getter == "GetBagItem" then
            return C_Container.GetContainerItemID(args[1], args[2])
        elseif getter == "GetHyperlink" then
            return C_Item.GetItemInfoInstant(args[1])
        elseif getter == "GetAuctionItem" and GetAuctionItemLink then
            local link = GetAuctionItemLink(args[1], args[2])
            if link then return C_Item.GetItemInfoInstant(link) end
        end
    end
    return data.id
end

local function addItemEstimate(tooltip, itemID)
    if not itemID then return end
    local recipe = addon.recipeItems[itemID]
    local spellID = recipe and recipe.spell
    if not spellID then
        local recipes = AtlasLoot and AtlasLoot.Data and AtlasLoot.Data.Recipe
        local record = recipes and recipes.GetRecipeData(itemID)
        spellID = record and record[3]
    end
    if not spellID then return end

    -- Both the item callback and the AH setter can run for the same hover.
    -- Check rendered lines so clearing or rebuilding the tooltip resets this naturally.
    local prefix = tooltip:GetName() .. "TextLeft"
    for index = 1, tooltip:NumLines() do
        local line = _G[prefix .. index]
        if line and line:GetText() == "Crafting cost" then return end
    end
    addEstimate(tooltip, spellID, recipe)
end

TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
    if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip and tooltip ~= GameTooltipTooltip then return end
    addItemEstimate(tooltip, tooltipItemID(tooltip, data))
end)

-- Browse rows may build a composite recipe tooltip. Read the actual listing
-- after the setter finishes, even if its item-data callback only saw the preview.
if GameTooltip.SetAuctionItem and GetAuctionItemLink then
    hooksecurefunc(GameTooltip, "SetAuctionItem", function(tooltip, list, index)
        local link = GetAuctionItemLink(list, index)
        if link then addItemEstimate(tooltip, C_Item.GetItemInfoInstant(link)) end
    end)
end
if GameTooltip.SetItemKey then
    hooksecurefunc(GameTooltip, "SetItemKey", function(tooltip, itemID)
        addItemEstimate(tooltip, itemID)
    end)
end
hooksecurefunc(GameTooltip, "SetHyperlink", function(tooltip, link)
    if type(link) == "string" and link:find("item:", 1, true) then
        addItemEstimate(tooltip, C_Item.GetItemInfoInstant(link))
    end
end)
