# Production Scheduling and Battery Sizing

How much smaller can a battery be if a factory can delay a few production batches while meeting the same grid peak limit and delivery deadlines? This MATLAB project compares production scheduling, battery dispatch, and their joint optimization. It also tests battery sizing and economics on a full year of measured German industrial electricity demand.

## Main results

- **Synthetic factory.** At a 250 kW grid limit and a 100 kW battery power limit, allowing up to 60 minutes of delay per batch reduced nominal storage from **223.68 kWh to 92.11 kWh**, a **58.8% reduction**, while completing all eight batches by their deadlines. [Delay sweep](results/study06_delay_sensitivity.csv)
- **Measured LG 30 load.** Both optimized dispatch and headroom control held the 2017 grid peak to **134.8 kW** from **168.5 kW** with **36.68 kWh** of storage and a 40 kW battery power limit. The headroom controller charges when the grid has spare capacity below the cap and discharges when factory demand would exceed it. [Full-year dispatch chart](results/step7_LG30_20170101_365d_P40_headroom_full_year.png)
- **Annual tariff scenarios.** At the Westnetz benchmark, the cost-optimal battery saved about **€151/year for LG 30** and **€146/year for LG 21**, after annualized investment, maintenance, and energy losses. Both profiles favored zero battery capacity at the Berlin rate. The high-load gap case reduced those Westnetz savings to about **€48/year** and **€0/year**, respectively. [Plant comparison](results/plant_tariffs_2017_P40_ranking.csv)

## Reproduce the studies

Open the repository folder in MATLAB. The optimization studies require **Optimization Toolbox** and have been run in **MATLAB R2025b**. Both original dataset files are in `Data/`.

```matlab
study01_factory_load
delaySweep = study06_delay_sensitivity;

measured = study07_measured_load_sizing(DispatchPolicy="headroom");
annual = study09_annual_tariff_analysis(Plant="LG 30");
plants = study10_plant_tariff_comparison;
```

| Studies | Analysis |
| --- | --- |
| 01–03 | Synthetic factory load, rule-based battery dispatch, and minimum storage for a fixed production schedule |
| 04–06 | Scheduling with job and machine constraints, joint scheduling and storage, and sensitivity to allowed delay |
| 07–08 | Measured-load battery sizing and economic screening from a shorter measurement window |
| 09–10 | Full-year tariff sensitivity for one plant and comparison across the 2017 profiles |

Study 07 defaults to all of 2017. Set `NumDays=30` for the January example. The scripts write plots and data tables to `results/`.

## Data and assumptions

Fritz Braeuer (2020), *Load profile data of 50 industrial plants in Germany for one year*, Version 1.0, Zenodo, DOI `10.5281/zenodo.3899018`. The two included CSV files are unchanged copies distributed under the dataset's Creative Commons Attribution 4.0 International license. The default measured studies use the 2017 file with 30 plant labels and 15-minute average power readings. [Dataset and citation](https://doi.org/10.5281/zenodo.3899018) · [Data license](https://creativecommons.org/licenses/by/4.0/)

The annual model preserves the repeated autumn readings and fills 100 missing December intervals with same-month medians for the same weekday and time of day. A sensitivity case fills the gap with the observed December peak. LG 27 and LG 28 have identical readings and count once in the rankings. The aggregate load profiles support battery analysis. The production scheduling experiments use the synthetic factory, which supplies the batch and machine information.

The demand-rate sensitivity spans **€35.19 to €83.77/kW-year**, the published 2017 medium-voltage annual rates for the Berlin and Westnetz bands at or above 2,500 full-load hours. Actual site contracts are unknown. The comparison flags profiles below the band. Equipment prices, fixed installation, maintenance, and the electricity price for battery losses are model inputs. [Berlin tariff, p. 3](https://www.stromnetz.berlin/files/globalassets/dokumente/entgelte/zugang/entgelte-01.01.2017/nne-b-2017.pdf#page=3) · [Westnetz tariff, p. 1](https://www.westnetz.de/content/dam/revu-global/westnetz/documents/ueber-westnetz/unser-netz/netzentgelte-strom/preisblaetter-westnetz-strom-2017.pdf#page=1)
