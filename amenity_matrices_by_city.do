*==================================================================*
* amenity_matrices_by_city.do  --  run AFTER the mean-imputation do-file
*
* Same standard as amenity_matrices.do, city by city:
*   Panel A: raw correlations, lower triangle, diagonal blank
*   Panel B: row amenity on column amenity (controls, robust SE),
*            each pair estimated ONCE (lower triangle)
*   Heterogeneity: one test per pair (same lower triangle)
*       Y = a_city + b*X + d_K*(X x Karachi) + d_L*(X x Lahore) + G*Z + e
*       H0: d_K = d_L = 0   (joint F-test = equal slopes in all cities)
*   All panels list all 7 amenities on both axes.
*
* needs (once): ssc install heatplot ; ssc install palettes ; ssc install colrspace
*==================================================================*

local amen religious_sites has_rec_imp has_water_imp has_electricity_imp has_QOL_imp resid_util_imp has_security_imp
local nice Religious Recreation Water Electricity QOL ResidUtil Security
local ctrl society_map_subsociety DHA ln_area
local K : word count `amen'
local minN 30          // cities with fewer sectors in the sample are skipped

*--- common sample -------------------------------------------------
capture drop insample
gen byte insample = 1
foreach v in has_security_imp has_rec_imp has_water_imp has_electricity_imp has_QOL_imp resid_util_imp religious_sites ///
             society_map_subsociety DHA ln_area city_id {
    quietly replace insample = 0 if missing(`v')
}
display "amen: [`amen']"
display "ctrl: [`ctrl']"
capture drop city_n
bysort city_id: egen city_n = total(insample)

*--- cities compared (or type the three city_id values here) -------
levelsof city_id if insample & city_n >= `minN', local(cities)
* local cities 1 2 3
local incities = subinstr(trim("`cities'"), " ", ",", .)
foreach g of local cities {
    local cname_`g' : label (city_id) `g'
    display "city_id `g' = `cname_`g''"
}

*--- axis labels -----------------------------------------------------
local lab
forvalues i = 1/`K' {
    local nm : word `i' of `nice'
    local lab `lab' `i' "`nm'"
}

*==================================================================*
* Panels A and B, city by city (lower triangle only)
*==================================================================*
capture frame drop H
frame create H int city byte(r c) double(corr corr_p b b_se b_p)

foreach g of local cities {
    quietly correlate `amen' if insample & city_id == `g'
    local N = r(N)
    matrix R = r(C)
    forvalues i = 2/`K' {
        local y : word `i' of `amen'
        forvalues j = 1/`=`i'-1' {
            local x : word `j' of `amen'
            local r = R[`i',`j']
            local p = 2 * ttail(`N' - 2, abs(`r' * sqrt((`N' - 2) / (1 - `r'^2))))
            quietly regress `y' `x' `ctrl' if insample & city_id == `g', vce(robust)
            frame post H (`g') (`i') (`j') (`r') (`p') ///
                (_b[`x']) (_se[`x']) (2 * ttail(e(df_r), abs(_b[`x'] / _se[`x'])))
        }
    }
}

*==================================================================*
* Heterogeneity test, one per pair (lower triangle)
*==================================================================*
capture frame drop T
frame create T byte(r c) double(F het_p)

forvalues i = 2/`K' {
    local y : word `i' of `amen'
    forvalues j = 1/`=`i'-1' {
        local x : word `j' of `amen'
        quietly regress `y' c.`x'##i.city_id `ctrl' ///
            if insample & inlist(city_id, `incities'), vce(robust)
        quietly testparm c.`x'#i.city_id
        frame post T (`i') (`j') (r(F)) (r(p))
    }
}

*==================================================================*
* Heatmaps
*==================================================================*
local axes ylabel(`lab', angle(0) nogrid labsize(small)) ///
           xlabel(`lab', angle(45) nogrid labsize(small)) ///
           yscale(reverse range(0.5 `=`K'+0.5')) xscale(range(0.5 `=`K'+0.5')) ///
           ytitle("") xtitle("") aspectratio(1) graphregion(color(white))

frame H {
    gen double corr_sig = corr if corr_p < 0.10
    gen double b_sig    = b    if b_p    < 0.10

    * one symmetric scale for Panel B across all cities
    quietly summarize b
    local m = ceil(max(abs(r(min)), abs(r(max))) * 100) / 100
    if `m' == 0 local m = 0.01

    foreach v in corr corr_sig b b_sig {
        if inlist("`v'", "corr", "corr_sig") {
            local cuts -1(0.1)1
            local ttl "Panel A: raw correlations"
        }
        else {
            local cuts -`m'(`=`m'/10')`m'
            local ttl "Panel B: row amenity on column amenity (controls)"
        }
        if strpos("`v'", "sig") local ttl "`ttl', p < 0.10"

        local glist
        foreach g of local cities {
            heatplot `v' r c if city == `g', discrete ///
                colors(hcl diverging, intensity(.6)) cuts(`cuts') ///
                values(format(%4.2f) size(vsmall)) legend(off) ///
                `axes' title("`cname_`g''", size(medsmall)) ///
                name(g`g', replace) nodraw
            local glist `glist' g`g'
        }
        graph combine `glist', rows(1) xsize(15) ysize(5.5) ///
            title("`ttl'", size(medsmall)) graphregion(color(white))
        graph export "heat_bycity_`v'.png", replace width(3000)
    }
}

frame T {
    heatplot het_p r c, discrete ///
        cuts(0 0.01 0.05 0.10 1) ///
        colors("#99000d" "#ef3b2c" "#fc9272" "#f7f7f7") ///
        keylabels(, interval) values(format(%4.3f) size(vsmall)) ///
        `axes' title("Heterogeneity: p-value, H0 = equal slopes in all cities", size(medsmall))
    graph export "heat_heterogeneity_pvalues.png", replace width(2000)
}

*==================================================================*
* Export
*==================================================================*
frame H: export excel using "amenity_matrices_by_city.xlsx", sheet("by_city", replace) firstrow(variables)
frame T: export excel using "amenity_matrices_by_city.xlsx", sheet("heterogeneity", replace) firstrow(variables)
