# Production Scheduling and Battery Sizing

Can a factory lower peak demand by moving a few batch starts? This MATLAB project tests that question on a simulated four-machine factory, then evaluates battery sizing and economics using a full year of measured German industrial demand.

| Experiment | Main result |
| --- | --- |
| Reschedule production | The simulated factory peak fell from **350 to 210 kW**, and all eight batches met their deadlines. |
| Combine scheduling and storage | Up to one hour of batch flexibility cut the battery capacity needed for a 250 kW grid limit from **223.68 to 92.11 kWh**. |
| Test a full year of measured demand | A **36.68 kWh** battery reduced LG 30's simulated annual grid peak by **20%**. The cost-optimal peak cut under the Westnetz benchmark was **9.5%**. |

## Step-by-step walkthrough

### Simulated factory

#### 01. Build the factory load profile

Model one day in 15-minute intervals. The press, oven, mixer, and CNC machine each process two batches, with a constant 50 kW background load. All four machines originally start batches together at 08:00 and 14:00. The combined profile peaks at **350 kW** and uses **2,620 kWh** over the day.

```matlab
study01_factory_load
```

![Original machine loads and combined factory demand, with two peaks of 350 kW and a 250 kW grid target](results/step1_factory.png)

#### 02. Simulate charging and discharging

Test a **300 kWh** battery rated at **100 kW** against the original schedule. The controller charges when factory demand leaves room below the 250 kW grid limit and discharges when factory demand exceeds it. This trial holds the grid peak to **250 kW**. Battery losses add **36.73 kWh** to grid electricity use over the day. In the power plot, positive values show discharging and negative values show charging.

```matlab
dispatch = study02_rule_based_dispatch(300, 100);
```

![Grid demand, signed battery power, and state of charge with a 300 kWh battery and a 250 kW grid limit](results/step2_E300_P100.png)

#### 03. Find the smallest battery for the fixed schedule

Use linear programming to choose the nominal capacity and dispatch for the same production schedule. With a **250 kW grid limit**, a **100 kW battery power limit**, and a **10–90% state-of-charge window**, the minimum nominal capacity is **223.68 kWh**. This becomes the battery-only reference for the joint study.

```matlab
sizing = study03_fixed_schedule_sizing(250, 100);
```

#### 04. Reschedule production to lower the peak

Allow each batch to start up to two hours later. The optimizer preserves every job's run time and deadline and prevents overlap on the same machine. It moves the oven batches by two hours and the CNC batches by 90 minutes. Scheduling alone reduces the peak from **350 to 210 kW (40%)**, with all eight batches completed and daily factory electricity use still **2,620 kWh**.

```matlab
schedule = study04_production_peak_optimization(2);
```

![Before-and-after factory demand and the original and staggered schedules for all eight batches](results/step4_delay2.png)

#### 05. Optimize the batch schedule and battery together

Choose batch start times, battery size, and dispatch in the same model. Keep the **250 kW grid limit** and **100 kW battery power limit**, and give each batch up to one hour of flexibility.

| Scenario | Nominal battery capacity |
| --- | ---: |
| Original schedule with optimized storage | 223.68 kWh |
| Flexible schedule with optimized storage | 92.11 kWh |
| Capacity avoided | **131.58 kWh (58.8%)** |

```matlab
joint = study05_joint_schedule_storage(1, 250, 100);
```

#### 06. Sweep the allowed start delay

Test delay allowances from **0 to 120 minutes** in 15-minute increments. Compare the minimum peak from scheduling alone with the capacity needed when scheduling and storage work together. At 60 minutes, scheduling alone still peaks at 350 kW. Shifting the batches changes how long demand stays high and reduces the storage needed. At 120 minutes, scheduling alone can meet the 250 kW limit. [Delay sweep data](results/study06_delay_sensitivity.csv)

```matlab
delaySweep = study06_delay_sensitivity;
```

![Battery capacity required and avoided across delay allowances, with scheduling-only peak demand below](results/study06_delay_sensitivity.png)

### Measured industrial demand and economics

#### 07. Size and simulate a battery on a full year of measured load

Use the 15-minute **LG 30** profile for all of 2017. Test a series of peak targets with battery power capped at 40 kW. A **36.68 kWh** battery met the **20% peak-cut target**, reducing the annual grid peak from **168.5 to 134.8 kW**. Both optimized dispatch and headroom control held the target through the modeled year. A 25% cut would require 42.13 kW of discharge at the highest interval, exceeding the power limit. [Sizing results](results/step7_LG30_20170101_365d_P40.csv) · [Dispatch comparison](results/step7_LG30_20170101_365d_P40_dispatch_comparison.csv)

```matlab
measured = study07_measured_load_sizing(Plant="LG 30", DispatchPolicy="headroom");
```

![LG 30 full-year sizing sweep, daily grid peaks, daily charging and discharging energy, and battery state-of-charge ranges](results/step7_LG30_20170101_365d_P40_headroom_full_year.png)

#### 08. Screen economics with a 30-day window

Use the first 30 days of LG 30 demand to estimate annual costs and savings. The calculation uses the window's maximum demand for annual billing and scales battery energy losses to a year. The Westnetz benchmark produces an initial estimate of **€323.82/year net savings** at a **17.5% peak cut**. [30-day tariff results](results/window_tariffs_LG30_20170101_30d_P40_tariffs.csv)

```matlab
windowCosts = study08_window_cost_analysis(Plant="LG 30", NumDays=30);
```

#### 09. Optimize net savings over the full year

Use all of 2017 to find the battery power, capacity, and annual peak that maximize net savings. The annual demand charge uses the highest 15-minute grid import of the year. Net savings account for annualized capital cost, maintenance, and the electricity used by battery conversion losses. [Full-year tariff sensitivity](results/annual_tariffs_LG30_2017_P40_rates.csv)

| 2017 annual demand tariff | Best LG 30 battery | Annual peak cut | Net savings |
| --- | --- | ---: | ---: |
| Berlin · €35.19/kW-year | 0 kW / 0 kWh | 0% | €0/year |
| Westnetz · €83.77/kW-year | 16.00 kW / 5.26 kWh | 9.5% | €151.03/year |

```matlab
annual = study09_annual_tariff_analysis(Plant="LG 30");
```

![LG 30 monthly peaks at the cost-optimal Westnetz settings, required capacity by technical target, and annual net savings across the tariff range](results/annual_tariffs_LG30_2017_P40.png)

#### 10. Compare plants under the same tariffs

Screen the 30 plant labels and count LG 27 and LG 28 once because their readings are identical. Among the 14 unique profiles that fit the 2,500 full-load-hour benchmark band, **LG 30** and **LG 21** show positive modeled net savings at the Westnetz rate. Both favor zero storage at the Berlin rate. A sensitivity case fills the missing December intervals with each plant's observed December peak.

| Plant | Westnetz peak cut | Westnetz net savings | Savings with high-load gap fill |
| --- | ---: | ---: | ---: |
| LG 30 | 9.5% | €151.03/year | €47.81/year |
| LG 21 | 30.7% | €145.65/year | €0/year |

```matlab
plants = study10_plant_tariff_comparison;
```

[Plant comparison figure](results/plant_tariffs_2017_P40.png) · [Plant ranking and sensitivity](results/plant_tariffs_2017_P40_ranking.csv)

## Run in MATLAB

Open the repository folder in **MATLAB R2025b** with **Optimization Toolbox** installed. Run Study 01 before Studies 02–06 so they can load the synthetic factory input. Studies 07–10 use the CSV data in `Data/`. The scripts export plots and tables to `results/`.

Change `Plant`, `NumDays`, or `BatteryPower_kW` in Study 07 to select a plant, shorten the window, or change the power limit. The economics studies use `MaxBatteryPower_kW` for their power limit.

```matlab
january = study07_measured_load_sizing(Plant="LG 30", NumDays=30, BatteryPower_kW=40);
otherPlant = study09_annual_tariff_analysis(Plant="LG 21", MaxBatteryPower_kW=40);
```

## Data and assumptions

**Industrial demand.** Fritz Braeuer's *Load profile data of 50 industrial plants in Germany for one year* contains the original 2016 and 2017 CSVs included under CC BY 4.0. The annual analysis retains repeated autumn clock readings and fills 100 missing December intervals with medians for the same weekday and time of day. The site-level readings support battery analysis. Applying the production model to a real plant would also require machine loads, batch start windows, run times, and deadlines. [Dataset](https://doi.org/10.5281/zenodo.3899018) · [Data license](https://creativecommons.org/licenses/by/4.0/)

**Tariffs and costs.** The 2017 Berlin and Westnetz benchmarks are medium-voltage annual demand rates for sites at or above 2,500 full-load hours. The measured sites' actual contracts are unknown. Cost assumptions include €300/kW of installed power, €300/kWh of nominal storage, €1,500 installation, a 10-year life at a 6% discount rate, annual maintenance of 1.5% of investment, and €0.20/kWh for conversion losses. [Berlin tariff, p. 3](https://www.stromnetz.berlin/files/globalassets/dokumente/entgelte/zugang/entgelte-01.01.2017/nne-b-2017.pdf#page=3) · [Westnetz tariff, p. 1](https://www.westnetz.de/content/dam/revu-global/westnetz/documents/ueber-westnetz/unser-netz/netzentgelte-strom/preisblaetter-westnetz-strom-2017.pdf#page=1)
