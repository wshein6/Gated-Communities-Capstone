cd "C:\Users\willi\Downloads"
import excel "GatedCommunitiesXLversion.xlsx", firstrow clear
clear 

import excel "original_amenities.xlsx", firstrow clear 

import excel "GatedCommunitiesXLversionmeanimpute.xlsx", firstrow clear
import excel "hospitals_universities_categorised.xlsx", sheet("Universities") firstrow clear


*doesnt work justthe file name
import "sector_amenities_imputed.dta", firstrow clear

ssc install outreg2
ssc install rdrobust, replace
ssc install rdplot, replace
ssc install rddensity, replace
ssc install ftools
ssc install reghdfe
ssc install heatplot, replace
ssc install palettes, replace
ssc install colrspace, replace




*test 

capture drop cityfe
reghdfe has_rec has_security has_water has_electricity has_QOL_test resid_util religious_sites society_map_subsociety DHA ln_area, absorb(cityfe = city_id) vce(cluster city_id)

//#variables
gen has_security =  (gate_restricted_entrance == 1 | general_security == 1| guards == 1 | wall == 1 | camera_based_surveillance ==1 | check_points == 1 | patrol == 1)

gen has_rec = (parks ==1 | public_amenities ==1 | commercial_areas ==1 | community_centers_clubs == 1)

gen has_util = (electricity_backup ==1 | electricity_grid_stations ==1 | gas_general == 1 | sewage_drainage_system ==1 | util_general ==1 | water_general ==1 | water_filtration_plants ==1 | water_overhead_tanks ==1 | water_underground_tanks ==1 | electricity_general == 1| electricity_underground_cable_co == 1)

gen has_water = (water_general ==1 | water_filtration_plants ==1 | water_overhead_tanks ==1 | water_underground_tanks ==1)

gen has_electricity= (electricity_backup ==1 | electricity_grid_stations ==1 | electricity_general == 1| electricity_underground_cable_co == 1 )

gen resid_util = (gas_general == 1 | sewage_drainage_system ==1 | util_general ==1)

gen has_QOL = (healthcare ==1 | roads_transport == 1 |governance ==1 | education == 1)

gen has_QOL_test = (healthcare ==1 | roads_transport == 1 |governance ==1 | education == 1)


gen ln_area = ln(area_km2)

gen in_lahore = (city == "lahore")

gen in_faisalabad = (city == "faisalabad")

gen in_bahawalpur = (city == "bahawalpur")

gen in_gujranwala = (city == "gujranwala")

gen in_gwadar = (city == "gwadar")

gen in_hyderabad = (city == "hyderabad")

gen in_islamabad = (city == "islamabad")

gen in_karachi = (city == "karachi")

gen in_multan = (city == "multan")

gen in_peshawar = (city == "peshawar" )

gen in_rawalpindi = (city == "rawalpindi")

gen in_sahiwal = (city == "sahiwal")

gen in_sargodha = (city == "sargodha")

gen in_sialkot = (city == "sialkot")

gen DHA = (society_map_parent_society_clean == "DHA Defence")

encode city, gen(city_id)

*dummies for pasting 
in_lahore in_faisalabad in_bahawalpur in_gujranwala in_gwadar in_hyderabad in_islamabad in_karachi in_multan in_peshawar in_rawalpindi in_sahiwal in_sargodha in_sialkot 

*FE Construction (cross sectional fixed effect adapted from armington cross sectional trade anaylsis)
egen city_fe = group(city) 
*13 cities, 8 is Lahore
fvset base 8 city_fe
tab city, gen(CITY)


xi: reg y x i.city

regdhfe y x, a(city)

tab city, gen(city_)
reg y x y city_*

//#Descrptive Stats 

eststo clear
eststo all: estpost tabstat area_km2, statistics(count sum mean sd min max) columns(statistics)
estout all using "areastats.csv", cells("count sum(fmt(2)) mean(fmt(3)) sd(fmt(3)) min(fmt(3)) max(fmt(3))") delimiter(",") replace

eststo clear
eststo all: estpost tabstat society_map_subsociety, statistics(count sum mean sd min max) columns(statistics)
estout all using "subsstatscoms.csv", cells("count sum(fmt(2)) mean(fmt(3)) sd(fmt(3)) min(fmt(3)) max(fmt(3))") delimiter(",") replace

eststo clear
eststo all: estpost tabstat gate_restricted_entrance healthcare has_security has_rec has_QOL, statistics(count sum mean sd min max) columns(statistics)
estout all using "sumstatscoms.csv", cells("count sum(fmt(2)) mean(fmt(3)) sd(fmt(3)) min(fmt(3)) max(fmt(3))") delimiter(",") replace


eststo clear
eststo n_city: estpost tabulate city_id
estout n_city using "obs_by_city.csv", cells("b(label(N)) pct(fmt(1) label(%))") delimiter(",") replace






//#Regs 
putexcel set "OLS_Regs.xlsx", sheet("Results") replace
**Reg 1: All
reg gate_restricted_entrance electricity_backup electricity_grid_stations gas_general  general_security guards healthcare parks patrol public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general wall water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education if  society_map_subsociety == 0


**Reg 2: Selected
reg gate_restricted_entrance electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education if  society_map_subsociety == 0
estimates store m1




lasso linear gate_restricted_entrance electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general wall water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education if  society_map_subsociety == 0, selection(cv)
lassocoef


reg gate_restricted_entrance parks religious_sites roads_transport sewage_drainage_system water_overhead_tanks water_filtration_plants education if society_map_subsociety == 0
estimates store m2


reg gate_restricted_entrance electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education 
estimates store m3

reg gate_restricted_entrance electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education if  society_map_subsociety == 0
estimates store m4

*security 
reg gate_restricted_entrance general_security guards wall if society_map_subsociety == 0
estimates store m5

reg has_security electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education if  society_map_subsociety == 0 
estimates store m6


*FE regs 
**setting up city FE
xtset city_id
xtreg gate_restricted_entrance electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education if  society_map_subsociety == 0, fe
estimates store m7

xtset city_id
xtreg gate_restricted_entrance electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education society_map_subsociety, fe
estimates store m8

xtset city_id
xtreg gate_restricted_entrance general_security guards wall  if  society_map_subsociety == 0, fe
estimates store m9






etable, estimates(m1 m2 m3 m4 m5 m6 m7 m8 m9) mstat(N) mstat(r2) export(present_results.xlsx, replace)

*dummies 


reg gate_restricted_entrance electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education in_lahore in_faisalabad in_bahawalpur in_gujranwala in_gwadar in_hyderabad in_islamabad in_karachi in_multan in_peshawar in_rawalpindi in_sahiwal in_sargodha in_sialkot  if  society_map_subsociety == 0 
estimates store m1

lasso linear gate_restricted_entrance electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education in_lahore in_faisalabad in_bahawalpur in_gujranwala in_gwadar in_hyderabad in_islamabad in_karachi in_multan in_peshawar in_rawalpindi in_sahiwal in_sargodha in_sialkot  if  society_map_subsociety == 0
lassocoef

*lasso
reg gate_restricted_entrance parks religious_sites roads_transport sewage_drainage_system water_overhead_tanks water_filtration_plants education in_islamabad in_karachi if society_map_subsociety == 0
estimates store m2

*subsociety status as regressor 
reg gate_restricted_entrance electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education in_lahore in_faisalabad in_bahawalpur in_gujranwala in_gwadar in_hyderabad in_islamabad in_karachi in_multan in_peshawar in_rawalpindi in_sahiwal in_sargodha in_sialkot society_map_subsociety 
estimates store m3

lasso linear gate_restricted_entrance electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education in_lahore in_faisalabad in_bahawalpur in_gujranwala in_gwadar in_hyderabad in_islamabad in_karachi in_multan in_peshawar in_rawalpindi in_sahiwal in_sargodha in_sialkot society_map_subsociety 
lassocoef 

reg gate_restricted_entrance electricity_backup parks religious_sites sewage_drainage_system water_overhead_tanks water_filtration_plants education if society_map_subsociety == 0 | society_map_subsociety == 1
estimates store m7

*for curiosity's sake, included state dummies 
reg gate_restricted_entrance electricity_backup parks religious_sites sewage_drainage_system water_overhead_tanks water_filtration_plants education in_lahore in_faisalabad in_bahawalpur in_gujranwala in_gwadar in_hyderabad in_islamabad in_karachi in_multan in_peshawar in_rawalpindi in_sahiwal in_sargodha in_sialkot if society_map_subsociety == 0 | society_map_subsociety == 1 
estimates store m4


*security regs 

reg gate_restricted_entrance general_security guards wall in_bahawalpur in_gujranwala in_gwadar in_hyderabad in_islamabad in_karachi in_multan in_peshawar in_rawalpindi in_sahiwal in_sargodha in_sialkot if society_map_subsociety == 0 | society_map_subsociety == 1 
estimates store m5

reg gate_restricted_entrance general_security guards wall in_bahawalpur in_gujranwala in_gwadar in_hyderabad in_islamabad in_karachi in_multan in_peshawar in_rawalpindi in_sahiwal in_sargodha in_sialkot society_map_subsociety
estimates store m6

reg has_security electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education in_bahawalpur in_gujranwala in_gwadar in_hyderabad in_islamabad in_karachi in_multan in_peshawar in_rawalpindi in_sahiwal in_sargodha in_sialkot if  society_map_subsociety == 0 | society_map_subsociety == 1
estimates store m8

reg has_security electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education in_bahawalpur in_gujranwala in_gwadar in_hyderabad in_islamabad in_karachi in_multan in_peshawar in_rawalpindi in_sahiwal in_sargodha in_sialkot society_map_subsociety
estimates store m9






etable, estimates(m1 m2 m3 m4 m5 m6 m7 m8 m9) mstat(N) mstat(r2) mstat(r2_a) export(newdummyregs.xlsx, replace)

*DHA Dummy 

reg gate_restricted_entrance electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education in_lahore in_faisalabad in_bahawalpur in_gujranwala in_gwadar in_hyderabad in_islamabad in_karachi in_multan in_peshawar in_rawalpindi in_sahiwal in_sargodha in_sialkot society_map_subsociety DHA
estimates store m1


reg gate_restricted_entrance electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education in_lahore in_faisalabad in_bahawalpur in_gujranwala in_gwadar in_hyderabad in_islamabad in_karachi in_multan in_peshawar in_rawalpindi in_sahiwal in_sargodha in_sialkot DHA if society_map_subsociety == 0
estimates store m2

reg gate_restricted_entrance electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education in_lahore in_faisalabad in_bahawalpur in_gujranwala in_gwadar in_hyderabad in_islamabad in_karachi in_multan in_peshawar in_rawalpindi in_sahiwal in_sargodha in_sialkot DHA if society_map_subsociety == 0 |  society_map_subsociety == 1
estimates store m3



reg gate_restricted_entrance electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education in_lahore in_faisalabad in_bahawalpur  in_islamabad DHA if society_map_subsociety == 0
estimates store m4

reg gate_restricted_entrance electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education in_lahore in_faisalabad in_bahawalpur in_islamabad in_karachi in_multan in_peshawar in_rawalpindi in_sahiwal in_sargodha in_sialkot society_map_subsociety DHA

etable, estimates(m1 m2 m3 m4) mstat(N) mstat(r2) mstat(r2_a) export(DHAdummyregs.xlsx, replace)

**Regs with city dummies, dha dummies, post lasso with distance 

area_km2

*all dummies
reg gate_restricted_entrance electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education commercial_areas community_centers_clubs in_lahore in_faisalabad in_bahawalpur in_islamabad in_karachi in_multan in_peshawar in_rawalpindi in_sahiwal in_sargodha in_sialkot society_map_subsociety DHA area_km2
estimates store m1

*lasso city dummies



*lasso total
lasso linear gate_restricted_entrance electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education commercial_areas community_centers_clubs in_lahore in_faisalabad in_bahawalpur in_islamabad in_karachi in_multan in_peshawar in_rawalpindi in_sahiwal in_sargodha in_sialkot society_map_subsociety DHA area_km2
lassocoef

reg gate_restricted_entrance electricity_backup electricity_grid_stations parks religious_sites roads_transport sewage_drainage_system water_overhead_tanks water_filtration_plants education community_centers_clubs DHA
estimates store m2

*main com. only

reg gate_restricted_entrance electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education commercial_areas community_centers_clubs in_lahore in_faisalabad in_bahawalpur in_islamabad in_karachi in_multan in_peshawar in_rawalpindi in_sahiwal in_sargodha in_sialkot DHA area_km2 if society_map_subsociety == 0
estimates store m3

lasso linear gate_restricted_entrance electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education commercial_areas community_centers_clubs in_lahore in_faisalabad in_bahawalpur in_islamabad in_karachi in_multan in_peshawar in_rawalpindi in_sahiwal in_sargodha in_sialkot DHA area_km2 if society_map_subsociety == 0
lassocoef

reg gate_restricted_entrance parks religious_sites roads_transport sewage_drainage_system water_filtration_plants water_overhead_tanks education community_centers_clubs in_karachi if society_map_subsociety == 0
estimates store m4 

etable, estimates(m1 m2 m3 m4) mstat(N) mstat(r2) mstat(r2_a) export(distanceregs.xlsx, replace)


**for presentation 

*FE ln(distance)



reg gate_restricted_entrance electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education commercial_areas community_centers_clubs city_fe society_map_subsociety DHA ln_area 
estimates store m1

*FE lasso 

lasso linear gate_restricted_entrance electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education commercial_areas community_centers_clubs city_fe society_map_subsociety DHA ln_area
lassocoef

reg gate_restricted_entrance electricity_backup electricity_grid_stations parks religious_sites sewage_drainage_system water_overhead_tanks water_filtration_plants education community_centers_clubs DHA ln_area if society_map_subsociety == 0 | society_map_subsociety == 1
estimates store m2

*By City Dummmies 
reg gate_restricted_entrance electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education commercial_areas community_centers_clubs in_lahore in_faisalabad in_bahawalpur in_islamabad in_karachi in_multan in_peshawar in_rawalpindi in_sahiwal in_sargodha in_sialkot society_map_subsociety DHA ln_area
estimates store m3

*Dummies Lasso 
lasso linear gate_restricted_entrance electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education commercial_areas community_centers_clubs in_lahore in_faisalabad in_bahawalpur in_islamabad in_karachi in_multan in_peshawar in_rawalpindi in_sahiwal in_sargodha in_sialkot society_map_subsociety DHA ln_area if society_map_subsociety == 0 | society_map_subsociety == 1 
lassocoef

reg gate_restricted_entrance electricity_backup electricity_grid_stations parks religious_sites sewage_drainage_system water_overhead_tanks water_filtration_plants education community_centers_clubs DHA if society_map_subsociety == 0 | society_map_subsociety == 1
estimates store m4

*main communities only 
reg gate_restricted_entrance electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education commercial_areas community_centers_clubs city_fe DHA ln_area if society_map_subsociety == 0
estimates store m5


*main communities lasso
lasso linear gate_restricted_entrance electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education commercial_areas community_centers_clubs city_fe DHA ln_area if society_map_subsociety == 0
lassocoef 

reg gate_restricted_entrance parks religious_sites sewage_drainage_system water_overhead_tanks water_filtration_plants education community_centers_clubs ln_area if society_map_subsociety == 0
estimates store m6
*has_security 
reg has_security electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education commercial_areas community_centers_clubs city_fe society_map_subsociety DHA ln_area
estimates store m7 
*has_security lasso
lasso linear has_security electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education commercial_areas community_centers_clubs city_fe society_map_subsociety DHA ln_area
lassocoef
reg has_security healthcare parks sewage_drainage_system water_general education community_centers_clubs society_map_subsociety
estimates store m8
etable, estimates(m1 m2 m3 m4 m5 m6 m7 m8) mstat(N) mstat(r2) mstat(r2_a) export(intermediatepresentation.docx, replace)

*Family regs 

*security regs 
reg has_security has_rec has_util has_QOL religious_sites city_fe society_map_subsociety DHA ln_area
estimates store m1

reg has_security has_rec has_water has_electricity has_QOL resid_util religious_sites city_fe society_map_subsociety DHA ln_area
estimates store m2

*general family regs 
reg has_rec has_security has_water has_electricity has_QOL resid_util religious_sites city_fe society_map_subsociety DHA ln_area
estimates store m3

reg has_water has_security has_rec has_electricity has_QOL resid_util religious_sites city_fe society_map_subsociety DHA ln_area
estimates store m4

reg has_electricity has_water has_security has_rec has_QOL resid_util religious_sites city_fe society_map_subsociety DHA ln_area
estimates store m5

reg has_QOL has_water has_security has_rec has_electricity resid_util religious_sites city_fe society_map_subsociety DHA ln_area
estimates store m6

reg resid_util has_QOL has_water has_security has_rec has_electricity religious_sites city_fe society_map_subsociety DHA ln_area
estimates store m7

etable, estimates(m1 m2 m3 m4 m5 m6 m7) mstat(N) mstat(r2) mstat(r2_a) export(familyregs.xlsx, replace)


*Lasso Fams
lasso linear has_security has_rec has_water has_electricity has_QOL resid_util religious_sites city_fe society_map_subsociety DHA ln_area
lassocoef

lasso linear has_rec has_security has_water has_electricity has_QOL resid_util religious_sites city_fe society_map_subsociety DHA ln_area
lassocoef



capture drop cityfe
*new FEs
reghdfe gate_restricted_entrance electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education commercial_areas community_centers_clubs society_map_subsociety DHA ln_area, absorb(cityfe = city_id) vce(cluster city_id)
estimates store m1
tabstat cityfe, by(city_id)


capture drop cityfe
reghdfe gate_restricted_entrance electricity_backup electricity_grid_stations gas_general healthcare parks public_amenities religious_sites roads_transport sewage_drainage_system telecom util_general water_general water_overhead_tanks water_underground_tanks roads_transport sewage_drainage_system util_general water_filtration_plants governance education commercial_areas community_centers_clubs society_map_subsociety DHA ln_area, absorb(cityfe = city_id) vce(cluster city_id)
tabstat cityfe, by(city_id)



*test 

capture drop cityfe
reghdfe has_rec has_security has_water has_electricity has_QOL_test resid_util religious_sites society_map_subsociety DHA, absorb(cityfe = city_id) vce(cluster city_id)




*famregs now with fes
capture drop cityfe
reghdfe has_security has_rec has_water has_electricity has_QOL_test resid_util religious_sites society_map_subsociety DHA ln_area, absorb(cityfe = city_id) vce(cluster city_id)
estimates store m2
tabstat cityfe, by(city_id)

capture drop cityfe
reghdfe has_rec has_security has_water has_electricity has_QOL_test resid_util religious_sites society_map_subsociety DHA ln_area, absorb(cityfe = city_id) vce(cluster city_id)
estimates store m3

capture drop cityfe
reghdfe has_water has_security has_rec has_electricity has_QOL_test resid_util religious_sites society_map_subsociety DHA ln_area, absorb(cityfe = city_id) vce(cluster city_id)
estimates store m4

capture drop cityfe
reghdfe has_electricity has_water has_security has_rec has_QOL_test resid_util religious_sites society_map_subsociety DHA ln_area, absorb(cityfe = city_id) vce(cluster city_id)
estimates store m5

capture drop cityfe
reghdfe has_QOL_test has_water has_security has_rec has_electricity resid_util religious_sites society_map_subsociety DHA ln_area, absorb(cityfe = city_id) vce(cluster city_id)
estimates store m6


capture drop cityfe
reghdfe resid_util has_QOL_test has_water has_security has_rec has_electricity religious_sites society_map_subsociety DHA ln_area, absorb(cityfe = city_id) vce(cluster city_id)
estimates store m7

etable, estimates(m1 m2 m3 m4 m5 m6 m7) showstars showstarsnote stars(.10 "*" .05 "**" .01 "***", attach(_r_b)) mstat(N) mstat(r2) mstat(r2_a) export(newfes12.xlsx, replace)

estimates replay m2
matrix list r(table)




//#mean imputation 

foreach v of varlist $indicators {

sum `v'

replace `v'='r(mean)' if `v'==.

}

//impute for all 

global amen_parts gate_restricted_entrance general_security guards wall camera_based_surveillance check_points patrol parks public_amenities commercial_areas community_centers_clubs electricity_backup electricity_grid_stations electricity_general electricity_underground_cable_co gas_general sewage_drainage_system util_general water_general water_filtration_plants water_overhead_tanks water_underground_tanks healthcare roads_transport governance education

foreach v of varlist $amen_parts {
    sum `v'
    replace `v' = r(mean) if `v' == .
}


//Area median imputation 

* flag what gets imputed (optional, for use as a control)
capture drop area_imp
gen byte area_imp = missing(area_km2) | area_km2 == 0

* city-level mean of positive areas
bysort city_id: egen double city_mean_areakm2 = mean(cond(area_km2 > 0, area_km2, .))
replace area_km2 = city_mean_areakm2 if area_km2 == . | area_km2 == 0
drop city_mean_areakm2

* log area from the imputed area
capture drop ln_area
gen ln_area = ln(area_km2)








//mean imputed families 

gen has_security_imp = max(gate_restricted_entrance, general_security, guards, wall, camera_based_surveillance, check_points, patrol)

gen has_rec_imp = max(parks, public_amenities, commercial_areas, community_centers_clubs)

gen has_util_imp = max(electricity_backup, electricity_grid_stations, gas_general, sewage_drainage_system, util_general, water_general, water_filtration_plants, water_overhead_tanks, water_underground_tanks, electricity_general, electricity_underground_cable_co)

gen has_water_imp = max(water_general, water_filtration_plants, water_overhead_tanks, water_underground_tanks)

gen has_electricity_imp = max(electricity_backup, electricity_grid_stations, electricity_general, electricity_underground_cable_co)

gen resid_util_imp = max(gas_general, sewage_drainage_system, util_general)

gen has_QOL_imp = max(healthcare, roads_transport, governance, education)

//reg test

capture drop cityfe
reghdfe has_security_imp has_rec_imp has_water_imp has_electricity_imp has_QOL_imp resid_util_imp religious_sites society_map_subsociety DHA ln_area, absorb(cityfe = city_id) vce(cluster city_id)
estimates store m9
tabstat cityfe, by(city_id)

etable, estimates(m9) showstars showstarsnote stars(.10 "*" .05 "**" .01 "***", attach(_r_b)) mstat(N) mstat(r2) mstat(r2_a) export(imputedamens.xlsx, replace)

estimates replay m9
matrix list r(table)


//#Correlation Matrix

//mean imputed
* =================================================================
* settings
* =================================================================
local amen has_security_imp has_rec_imp has_water_imp has_electricity_imp has_QOL_imp resid_util_imp religious_sites
local nice Security Recreation Water Electricity QOL ResidUtil Religious
local ctrl society_map_subsociety DHA ln_area

* =================================================================
* one common sample for both matrices
* =================================================================
capture drop insample
generate byte insample = !missing(city_id)
foreach v of local amen {
    replace insample = 0 if missing(`v')
}
foreach v of local ctrl {
    replace insample = 0 if missing(`v')
}
count if insample
tab city_id if insample

local k : word count `amen'

* =================================================================
* PANEL A: raw Pearson correlations, with p-values
* =================================================================
quietly correlate `amen' if insample
matrix C = r(C)
local N = r(N)
matrix PC = J(`k', `k', .)
forvalues i = 1/`k' {
    forvalues j = 1/`k' {
        if `i' != `j' {
            local r = C[`i', `j']
            matrix PC[`i', `j'] = 2 * ttail(`N' - 2, abs(`r') * sqrt((`N' - 2) / (1 - `r'^2)))
        }
    }
}
matrix rownames C = `nice'
matrix colnames C = `nice'

* =================================================================
* PANEL B: Y (row) on X (column), controls + city FE
* =================================================================
matrix B = J(`k', `k', .)
matrix PB = J(`k', `k', .)
local i = 0
foreach y of local amen {
    local ++i
    local j = 0
    foreach x of local amen {
        local ++j
        if `i' == `j' continue
        quietly reghdfe `y' `x' `ctrl' if insample, absorb(city_id) vce(cluster city_id)
        matrix B[`i', `j'] = _b[`x']
        matrix PB[`i', `j'] = 2 * ttail(e(df_r), abs(_b[`x'] / _se[`x']))
    }
}
matrix rownames B = `nice'
matrix colnames B = `nice'

* significant-only versions (blank where p >= 0.10)
matrix Csig = C
matrix Bsig = B
forvalues i = 1/`k' {
    forvalues j = 1/`k' {
        if PC[`i', `j'] >= .10 | `i' == `j' matrix Csig[`i', `j'] = .
        if PB[`i', `j'] >= .10 matrix Bsig[`i', `j'] = .
    }
}

* =================================================================
* heatmaps
* =================================================================
heatplot C, values(format(%4.2f)) color(hcl diverging, intensity(.7)) cuts(-1(.2)1) lower nodiagonal aspectratio(1) xlabel(, angle(45) labsize(small)) ylabel(, labsize(small)) title("A. Pairwise correlations (no controls)")
graph export "corr_raw.png", replace width(2000)

heatplot B, values(format(%4.2f)) color(hcl diverging, intensity(.7)) cuts(-.5(.1).5) nodiagonal aspectratio(1) xlabel(, angle(45) labsize(small)) ylabel(, labsize(small)) ytitle("Outcome (Y)") xtitle("Regressor (X)") title("B. Y on X, with controls and city FE")
graph export "corr_controls.png", replace width(2000)

heatplot Bsig, values(format(%4.2f)) color(hcl diverging, intensity(.7)) cuts(-.5(.1).5) nodiagonal aspectratio(1) xlabel(, angle(45) labsize(small)) ylabel(, labsize(small)) ytitle("Outcome (Y)") xtitle("Regressor (X)") title("B. Significant at 10% only")
graph export "corr_controls_sig.png", replace width(2000)

* =================================================================
* tables of the numbers
* =================================================================
estout matrix(C, fmt(2)) using "corr_raw.tex", style(tex) replace
estout matrix(B, fmt(2)) using "corr_controls.tex", style(tex) replace
putexcel set "corr_matrices.xlsx", sheet("Raw") replace
putexcel A1 = matrix(C), names nformat("0.00")
putexcel set "corr_matrices.xlsx", sheet("Controls") modify
putexcel A1 = matrix(B), names nformat("0.00")


//non mean imputed 

* =================================================================
* settings
* =================================================================
local amen has_security has_rec has_water has_electricity has_QOL_test resid_util religious_sites
local nice Security Recreation Water Electricity QOL ResidUtil Religious
local ctrl society_map_subsociety DHA ln_area

* =================================================================
* one common sample for both matrices
* =================================================================
capture drop insample
generate byte insample = !missing(city_id)
foreach v of local amen {
    replace insample = 0 if missing(`v')
}
foreach v of local ctrl {
    replace insample = 0 if missing(`v')
}
count if insample
tab city_id if insample

local k : word count `amen'

* =================================================================
* PANEL A: raw Pearson correlations, with p-values
* =================================================================
quietly correlate `amen' if insample
matrix C = r(C)
local N = r(N)
matrix PC = J(`k', `k', .)
forvalues i = 1/`k' {
    forvalues j = 1/`k' {
        if `i' != `j' {
            local r = C[`i', `j']
            matrix PC[`i', `j'] = 2 * ttail(`N' - 2, abs(`r') * sqrt((`N' - 2) / (1 - `r'^2)))
        }
    }
}
matrix rownames C = `nice'
matrix colnames C = `nice'

* =================================================================
* PANEL B: Y (row) on X (column), controls + city FE
* =================================================================
matrix B = J(`k', `k', .)
matrix PB = J(`k', `k', .)
local i = 0
foreach y of local amen {
    local ++i
    local j = 0
    foreach x of local amen {
        local ++j
        if `i' == `j' continue
        quietly reghdfe `y' `x' `ctrl' if insample, absorb(city_id) vce(cluster city_id)
        matrix B[`i', `j'] = _b[`x']
        matrix PB[`i', `j'] = 2 * ttail(e(df_r), abs(_b[`x'] / _se[`x']))
    }
}
matrix rownames B = `nice'
matrix colnames B = `nice'

* significant-only versions (blank where p >= 0.10)
matrix Csig = C
matrix Bsig = B
forvalues i = 1/`k' {
    forvalues j = 1/`k' {
        if PC[`i', `j'] >= .10 | `i' == `j' matrix Csig[`i', `j'] = .
        if PB[`i', `j'] >= .10 matrix Bsig[`i', `j'] = .
    }
}

* =================================================================
* heatmaps
* =================================================================
heatplot C, values(format(%4.2f)) color(hcl diverging, intensity(.7)) cuts(-1(.2)1) lower nodiagonal aspectratio(1) xlabel(, angle(45) labsize(small)) ylabel(, labsize(small)) title("A. Pairwise correlations (no controls)")
graph export "corr_raw.png", replace width(2000)

heatplot B, values(format(%4.2f)) color(hcl diverging, intensity(.7)) cuts(-.5(.1).5) nodiagonal aspectratio(1) xlabel(, angle(45) labsize(small)) ylabel(, labsize(small)) ytitle("Outcome (Y)") xtitle("Regressor (X)") title("B. Y on X, with controls and city FE")
graph export "corr_controls.png", replace width(2000)

heatplot Bsig, values(format(%4.2f)) color(hcl diverging, intensity(.7)) cuts(-.5(.1).5) nodiagonal aspectratio(1) xlabel(, angle(45) labsize(small)) ylabel(, labsize(small)) ytitle("Outcome (Y)") xtitle("Regressor (X)") title("B. Significant at 10% only")
graph export "corr_controls_sig.png", replace width(2000)

* =================================================================
* tables of the numbers
* =================================================================
estout matrix(C, fmt(2)) using "corr_raw.tex", style(tex) replace
estout matrix(B, fmt(2)) using "corr_controls.tex", style(tex) replace
putexcel set "corr_matrices.xlsx", sheet("Raw") replace
putexcel A1 = matrix(C), names nformat("0.00")
putexcel set "corr_matrices.xlsx", sheet("Controls") modify
putexcel A1 = matrix(B), names nformat("0.00")



//#Heterogenity Matrix first attempt
* =================================================================
* settings
* =================================================================
local amen has_security_imp has_rec_imp has_water_imp has_electricity_imp has_QOL_imp resid_util_imp religious_sites
local nice Security Recreation Water Electricity QOL ResidUtil Religious
local ctrl society_map_subsociety DHA ln_area
* skip cities with fewer societies than this
local minN 20

capture drop insample
capture drop city_n
generate byte insample = !missing(city_id)
foreach v of local amen {
    replace insample = 0 if missing(`v')
}
foreach v of local ctrl {
    replace insample = 0 if missing(`v')
}
bysort city_id: egen city_n = total(insample)
tab city_id if insample

local k : word count `amen'

* long results file: one row per city x pair
tempname R
postfile `R' int city_id str20 y str20 x double(rho p_rho b se p_b) int n using "city_pairs.dta", replace

* =================================================================
* city by city: panel A and panel B
* =================================================================
levelsof city_id if insample, local(cities)
local graphsA ""
local graphsB ""
foreach c of local cities {
    quietly count if insample & city_id == `c'
    local nc = r(N)
    if `nc' < `minN' {
        display as text "city `c': `nc' societies, skipped (fewer than `minN')"
        continue
    }
    local cname : label (city_id) `c'
    matrix C = J(`k', `k', .)
    matrix B = J(`k', `k', .)
    local i = 0
    foreach y of local amen {
        local ++i
        local j = 0
        foreach x of local amen {
            local ++j
            if `i' == `j' continue

            * panel A: correlation (blank if either family never varies in this city)
            local pr = .
            quietly correlate `y' `x' if insample & city_id == `c'
            local rho = r(rho)
            local nn = r(N)
            if `rho' < . {
                matrix C[`i', `j'] = `rho'
                if abs(`rho') < 1 local pr = 2 * ttail(`nn' - 2, abs(`rho') * sqrt((`nn' - 2) / (1 - `rho'^2)))
            }

            * panel B: Y on X with controls; one city, so no FE, robust SEs
            local b = .
            local s = .
            local pb = .
            capture quietly regress `y' `x' `ctrl' if insample & city_id == `c', vce(robust)
            if !_rc {
                capture local s0 = _se[`x']
                if !_rc {
                    if `s0' > 0 & `s0' < . {
                        local b = _b[`x']
                        local s = `s0'
                        local pb = 2 * ttail(e(df_r), abs(`b' / `s'))
                        matrix B[`i', `j'] = `b'
                    }
                }
            }
            post `R' (`c') ("`y'") ("`x'") (`rho') (`pr') (`b') (`s') (`pb') (`nc')
        }
    }
    matrix rownames C = `nice'
    matrix colnames C = `nice'
    matrix rownames B = `nice'
    matrix colnames B = `nice'

    heatplot C, values(format(%3.2f) size(vsmall)) color(hcl diverging, intensity(.7)) cuts(-1(.2)1) lower nodiagonal aspectratio(1) xlabel(, angle(45) labsize(vsmall)) ylabel(, labsize(vsmall)) legend(off) title("`cname' (N=`nc')", size(medsmall)) name(gA_`c', replace) nodraw
    heatplot B, values(format(%3.2f) size(vsmall)) color(hcl diverging, intensity(.7)) cuts(-1(.2)1) nodiagonal aspectratio(1) xlabel(, angle(45) labsize(vsmall)) ylabel(, labsize(vsmall)) legend(off) title("`cname' (N=`nc')", size(medsmall)) name(gB_`c', replace) nodraw
    local graphsA `graphsA' gA_`c'
    local graphsB `graphsB' gB_`c'
}
postclose `R'

graph combine `graphsA', cols(3) title("A. Correlations by city (no controls)")
graph export "corr_raw_by_city.png", replace width(3000)
graph combine `graphsB', cols(3) title("B. Y (row) on X (column) with controls, by city")
graph export "corr_controls_by_city.png", replace width(3000)

* =================================================================
* heterogeneity test: does the Y-on-X slope differ across cities?
* =================================================================
matrix H = J(`k', `k', .)
local i = 0
foreach y of local amen {
    local ++i
    local j = 0
    foreach x of local amen {
        local ++j
        if `i' == `j' continue
        capture quietly regress `y' c.`x'##i.city_id `ctrl' if insample & city_n >= `minN', vce(robust)
        if !_rc {
            capture quietly testparm c.`x'#i.city_id
            if !_rc matrix H[`i', `j'] = r(p)
        }
    }
}
matrix rownames H = `nice'
matrix colnames H = `nice'
heatplot H, values(format(%4.2f)) color(plasma) cuts(0 .01 .05 .10 1) nodiagonal aspectratio(1) xlabel(, angle(45) labsize(small)) ylabel(, labsize(small)) ytitle("Outcome (Y)") xtitle("Regressor (X)") title("Does the relationship differ across cities? (p-values)")
graph export "heterogeneity_pvalues.png", replace width(2000)

* =================================================================
* export the city-by-pair numbers
* =================================================================
preserve
use "city_pairs.dta", clear
export delimited using "city_pairs.csv", replace
export excel using "city_pairs.xlsx", firstrow(variables) replace
restore