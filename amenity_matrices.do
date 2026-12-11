*==================================================================*
* amenity_matrices.do  --  run AFTER the mean-imputation do-file
*
*   Panel A: raw correlations, lower triangle (each pair once,
*            diagonal blank); both axes still list all 7 amenities
*   Panel B: controlled regressions, each pair estimated ONCE
*            row = dependent amenity, column = regressor
*            (lower triangle only: Recreation on Security is run,
*             Security on Recreation is not)
*            Both axes still list all 7 amenities; the unused
*            upper triangle and diagonal are left blank.
*
* needs (once): ssc install heatplot ; ssc install palettes ;
*               ssc install colrspace ; ssc install reghdfe ; ssc install ftools
*==================================================================*
*adjust for variables of inerest 
local amen religious_sites has_rec_imp has_water_imp has_electricity_imp has_QOL_imp resid_util_imp has_security_imp
*adjust for labels
local nice Religious Recreation Water Electricity QOL ResidUtil Security
*adjust for controls
local ctrl society_map_subsociety DHA ln_area
local K : word count `amen'

*--- one common sample for both panels ----------------------------
capture drop insample
gen byte insample = 1
markout insample `amen' `ctrl' city_id
count if insample

*--- axis labels: 1 "Security" 2 "Recreation" ... -----------------
local lab
forvalues i = 1/`K' {
    local nm : word `i' of `nice'
    local lab `lab' `i' "`nm'"
}

*--- empty K x K matrices ------------------------------------------
foreach M in C CP B BSE BP {
    matrix `M' = J(`K', `K', .)
    matrix rownames `M' = `nice'
    matrix colnames `M' = `nice'
}

*==================================================================*
* Panel A: raw correlations, lower triangle (row i, column j < i)
*==================================================================*
quietly correlate `amen' if insample
local N = r(N)
matrix R = r(C)
forvalues i = 2/`K' {
    forvalues j = 1/`=`i'-1' {
        local r = R[`i',`j']
        local t = `r' * sqrt((`N' - 2) / (1 - `r'^2))
        matrix C[`i',`j']  = `r'
        matrix CP[`i',`j'] = 2 * ttail(`N' - 2, abs(`t'))
    }
}

*==================================================================*
* Panel B: controlled coefficients, each pair once (lower triangle)
*   row i = dependent variable, column j = regressor, j < i
*==================================================================*
forvalues i = 2/`K' {
    local y : word `i' of `amen'
    forvalues j = 1/`=`i'-1' {
        local x : word `j' of `amen'
        quietly reghdfe `y' `x' `ctrl' if insample, absorb(city_id) vce(cluster city_id)
        matrix B[`i',`j']   = _b[`x']
        matrix BSE[`i',`j'] = _se[`x']
        matrix BP[`i',`j']  = 2 * ttail(e(df_r), abs(_b[`x'] / _se[`x']))
    }
}

matrix list C,  format(%6.3f) title("Panel A: correlations")
matrix list B,  format(%6.3f) title("Panel B: coefficient (row on column)")

*==================================================================*
* Long table of cells (one row per row/column pair) for plotting
*==================================================================*
capture frame drop H
frame create H byte(r c) double(corr corr_p b b_se b_p)
forvalues i = 1/`K' {
    forvalues j = 1/`K' {
        frame post H (`i') (`j') (C[`i',`j']) (CP[`i',`j']) ///
                     (B[`i',`j']) (BSE[`i',`j']) (BP[`i',`j'])
    }
}

*==================================================================*
* Heatmaps: full version and significant-only (p < 0.10) version
*==================================================================*
frame H {
    gen double corr_sig = corr if corr_p < 0.10
    gen double b_sig    = b    if b_p    < 0.10

    * symmetric colour scale for Panel B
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
            local ttl "Panel B: row amenity on column amenity (controls + city FE)"
        }
        if strpos("`v'", "sig") local ttl "`ttl', p < 0.10"

        heatplot `v' r c, discrete ///
            colors(hcl diverging, intensity(.6)) cuts(`cuts') ///
            values(format(%4.2f) size(vsmall)) ///
            ylabel(`lab', angle(0) nogrid labsize(small)) ///
            xlabel(`lab', angle(45) nogrid labsize(small)) ///
            yscale(reverse range(0.5 `=`K'+0.5')) ///
            xscale(range(0.5 `=`K'+0.5')) ///
            ytitle("") xtitle("") aspectratio(1) ///
            title("`ttl'", size(medsmall)) graphregion(color(white))
        graph export "heat_`v'.png", replace width(2000)
    }
}

*==================================================================*
* Export
*==================================================================*
putexcel set "amenity_matrices.xlsx", sheet("A_corr") replace
putexcel A1 = matrix(C), names nformat("0.000")
local sheets A_pvalue B_coef B_se B_pvalue
local mats   CP       B      BSE  BP
forvalues k = 1/4 {
    local s : word `k' of `sheets'
    local M : word `k' of `mats'
    putexcel set "amenity_matrices.xlsx", sheet("`s'") modify
    putexcel A1 = matrix(`M'), names nformat("0.000")
}
frame H: export excel using "amenity_matrix_cells.xlsx", firstrow(variables) replace
