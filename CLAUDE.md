# NERSC HYCOM-CICE with NUOPC and CICE 6

## Goal

Add the DMI NUOPC coupling with CICE 6 to NERSC-HYCOM-CICE, next to the
existing ESMF coupling with CICE 5.1. This is a merge of two working
systems, not a new coupling.

- **Now:** both systems live in parallel in the same repository. The user
  chooses one when compiling and setting up an experiment. The existing
  system stays the default and must give the same results as before.
- "The same results as before" means the existing system compared with
  itself, before and after this work. It does not mean the new system
  agreeing with the old one: the two will never give the same result.
  See step 10.
- **Long term:** the new system replaces the ESMF coupling and CICE 5.1.
  Removing the old system is not part of this work. Do not delete or
  prepare to delete it.

## Two systems in parallel

| | Existing (default) | New |
|---|---|---|
| Coupling | ESMF, inside `mod_hycom.F90` | NUOPC, shared coupler |
| Sea ice | CICE 5.1, `cice/Release-5.1/` | CICE 6, own folder |
| HYCOM source | shared | shared |
| Build folder, executable | as now | separate, with their own names |
| `ice_in`, ice restart files | as now | separate, CICE 6 format |

- One HYCOM source for both. Use compile switches where they differ, and
  keep the differences few. Do not copy the HYCOM source.
- Do not edit `cice/Release-5.1/`, the existing ESMF code or existing
  experiments unless I agree.
- It must be possible to build all combinations from the same checkout
  without one overwriting the other.

### Three combinations (decided)

Exactly these three must build and run.

A fourth, HYCOM 2.2.98 with CICE 6, is not supported and cannot be asked
for: `compile_model.sh` has no notion of CICE 6 at all, and the CICE 6
script only ever uses HYCOM v2.3. So there is nothing to refuse and no
guard is needed. `compile_model.sh` stays untouched (decided), which is
also the strongest guarantee that combinations 1 and 2 are unaffected by
this work.

| | HYCOM | Sea ice | Coupling | Status |
|---|---|---|---|---|
| 1 | 2.2.98 | CICE 5.1 | ESMF | exists, default |
| 2 | 2.3 | CICE 5.1 | ESMF | exists |
| 3 | 2.3 | CICE 6 | NUOPC | new |

### Combination 3 has its own build script (decided)

Combinations 1 and 2 are compiled by `bin/compile_model.sh`, which must
be run in an experiment directory: it reads `V` from `EXPT.src`, `idm`
and `jdm` from `blkdat.input`, and passes the grid size to CICE 5.1's
`comp_ice.esmf`. The build therefore belongs to one experiment.

Combination 3 does not depend on the domain:

- HYCOM is built with `-DRELO`, so it reads the dimensions at run time.
- CICE 6 reads its grid from `ice_in`.
- The coupler has no fixed dimensions.

So it gets its own script, built once per machine and compiler and used
by any region and experiment. This also means `compile_model.sh` does
not have to change at all, and combinations 1 and 2 cannot be broken by
this work.

`bin/compile_hycom_cice_nuopc.sh` does this. It is written; nothing has been
compiled with it yet.

    compile_hycom_cice_nuopc.sh [options] <compiler> [HYCOM] [CICE]

- Run from anywhere. It does not read `EXPT.src` or `blkdat.input`.
- Builds the two libraries that are asked for, `libhycom_<compiler>.a`
  and `libcice_<compiler>.a`, and **always** relinks the coupler. So
  `compile_hycom_cice_nuopc.sh ifx CICE` rebuilds CICE only and relinks against the
  HYCOM library that is already there. With no component named, both are
  built.
- It does **not** build ESMF. On Betzy ESMF is a module, version above
  7, so NUOPC is in it. Asking for `ESMF` gives an error that says so.
- Modules are not loaded by the script. The CICE environment file is
  csh and this is bash, and keeping the module list in two places would
  only let them drift. Load the modules first; the script then checks
  the toolchain and stops early if something is missing.
- It reads `ESMFMKFILE`, or derives it from `EBROOTESMF`, and prints the
  ESMF version and the compiler out of `esmf.mk`, with a warning not to
  trust the directory name.
- Build goes to `$NHCROOT/build_nuopc/<site>.<compiler>.sig<n>_<n>t/`,
  which is in `.gitignore`. The equation of state is in the directory
  name, so several can stand side by side.
- `-s SIGVER` takes the same 1..8 table as `compile_model.sh`.
  `-t` turns OpenMP off for all parts at once, `-d` is debug,
  `-u` refreshes the HYCOM source in the build directory.
- `compile_model.sh` is **not changed**, so combinations 1 and 2 cannot
  be affected by any of this. TODO: still add the check there that
  refuses CICE 6 and points here, which is where "stop with a clear
  message" belongs.

### The `nuopc` make target

`make esmf` could not be used for combination 3. `MODS` contains
`mod_esmf_utils.o`, and `mod_esmf_utils.F90` does `use ESMF`
unconditionally, falling back to the ESMF 4 name `ESMF_Mod` when
`NERSC_USE_ESMF` is unset, so it cannot compile against ESMF 8. It is
only needed by `hycom_cice.F90` and `hycom_cice_nersc.F90`, the ESMF
driver mains, and nothing in `MODS` or `OBJS` depends on it.

So `HYCOM_NERSC_src_v2.3/Makefile` has a new target:

    MODS_NUOPC = $(filter-out mod_esmf_utils.o,$(MODS))
    nuopc:  $(MODS_NUOPC) $(OBJS)

Checked with `make -n`: the target builds 52 objects, all of `MODS` and
`OBJS` including `mod_NERSCnml.o` and `mod_netcdf_util.o`, and no
`mod_esmf_utils`. The `esmf`, `hycom_cice` and `hycom_cice_nersc`
targets are untouched. This is still a change to shared code, so
combinations 1 and 2 must be rebuilt and compared, as "How to work"
says. That has not been done.

Also checked with `make -n`, since the compilers are not on the local
box: `-DUSE_NUOPC_CESMBETA -DDMI_CICE_COUPLED` are passed and
`NERSC_USE_ESMF` and `USE_ESMF4` are not; `-s` changes `-DEOS_SIG*` and
`-DEOS_*T`; `-t` removes `-qopenmp` everywhere; `-r8` is on HYCOM only;
the netCDF include points at the module path.

## One shared coupler (decided)

DMI and NERSC use the same coupler code. Do not make a NERSC copy.

- The coupler stays in its own repository (now `DMI_HYCOM_CICE`). The
  NERSC repository points to a fixed version of it. Suggest how in the
  plan; a git submodule is the obvious choice.
- With all options at their defaults, the coupler must behave exactly as
  it does at DMI now. NERSC's features are options that are off by
  default:
  - atmospheric forcing sent from HYCOM;
  - ice algae fields for `IA_DRIFT` (later, on hold);
  - ice velocity to HYCOM, if NERSC needs it.
- Prefer options in the coupler's namelist, read at run time. Use compile
  switches only where the code cannot compile without them, for example
  for variables that exist in only one of the HYCOM versions.
- Name options after what they do, not after the institute: for example
  `atm_from_ocean`, not `nersc_mode`.
- Paths, machines, compilers and run scripts do not belong in the shared
  code. Each institute keeps its own build and run scripts.
- The coupler must compile with both DMI's and NERSC's HYCOM. Report every
  place where they need different code; the best solution may be to make
  the two HYCOM versions equal there.
- Keep changes in CICE 6 few and general, so they can be offered to the
  CICE Consortium. The driver `nuopc/dmi` is already there.
- Make coupler changes on a branch in the coupler repository, separate
  from changes in the NERSC repository.
- Test every coupler change in both set-ups: with the DMI defaults
  (results unchanged) and with the NERSC options.
  TODO: a small DMI test case that can be run where Claude works, or who
  runs it at DMI.

## Who I am

I wrote the DMI NUOPC coupler. I also updated the DMI HYCOM code myself,
so that it is practically identical to NERSC's HYCOM v2.3.

- Ask me about design choices in the coupler instead of guessing.
- Treat remaining differences between DMI's and NERSC's HYCOM as
  intentional. Ask before removing any of them.

## Code

All paths are below `~/git_repo/`.

| Part | Where | Version |
|---|---|---|
| NERSC system | `NERSC-HYCOM-CICE/`, branch `CICE6` off `develop` 55321adc | work goes to the fork, github.com/TillRasmussen |
| DMI coupler | `DMI_HYCOM_CICE/` (github.com/TillRasmussen) | `master`, 5c31a2f, 2026-10-26 |
| CICE 6, clean | `CICE_BASIC/CICE/`, branch `main` | 6.6.3, 650d5e01 |
| CICE 6, NERSC | `CICE6_NERSC/CICE/`, worktree, branch `CICE6_NERSC` | + betzy_ifx files |
| DMI system | `DMI/HYCOM_CICE/` | `main`, 517dd8b |
| DMI HYCOM | `DMI/HYCOM_CICE/src/HYCOM-src_20261216.tgz`, plus `src/DMI_mods/HYCOM-src/` | 2026-12-16 |
| DMI changes in CICE 6 | `DMI/HYCOM_CICE/src/DMI_mods/CICE/` | 2026-12-16 |
| ESMF | `ESMF/esmf-8.9.1/`, built `Linux.gfortran.64.openmpi.default` | 8.9.1 |

`DMI/HYCOM_CICE/src/Build_HYCOM_CICE.bash` is the DMI build. It fetches
clean CICE and clean `DMI_HYCOM_CICE`, copies `DMI_mods/` over them, and
then compiles. So `DMI_mods/` is the complete list of DMI's changes.

DMI's changes to HYCOM are only: `mod_hycom.F90`, `mod_momtum.F90`,
`mod_restart.F90`, `thermf.F90`, `mod_dimensions.F90`, `mod_relaxsst.F90`
(DMI only, not in NERSC), plus `Makefile` and `config/`.

### CICE 6 source (decided)

Work on branch `CICE6_NERSC`, taken off clean `CICE_BASIC/CICE` at
6.6.3, 650d5e01, and pushed to `github.com/TillRasmussen/CICE`. NERSC's
additions to CICE go on that branch, in CICE's own layout, not into the
NERSC repository. Do not copy `DMI_mods/CICE/` into either.

**Two directories, one repository.** `CICE6_NERSC/CICE/` is a git
worktree of `CICE_BASIC/CICE`, so the branch has a working directory of
its own:

| Directory | Branch | What it is |
|---|---|---|
| `CICE_BASIC/CICE/` | `main` | yours, another piece of work. Leave alone. |
| `CICE6_NERSC/CICE/` | `CICE6_NERSC` | this work |

- Build and edit in `CICE6_NERSC/CICE/`.
  `compile_hycom_cice_nuopc.sh` looks there, and deliberately does not
  look in `CICE_BASIC/CICE`, which is on `main` and has no
  `betzy_ifx` files.
- They share one `.git`, so a commit on either is visible to both, but
  a branch can only be checked out in one worktree at a time.
- `icepack` is a submodule and was initialised separately in the
  worktree. A new worktree needs
  `git submodule update --init --recursive`.
- `main` in `CICE_BASIC/CICE` carries uncommitted changes that belong
  to that other work (`io_suite.ts`, `set_nml.alltracers`,
  `set_nml.pondtopo`, `histall_suite.ts`). `CICE6_NERSC` was branched
  from the commit, not the working tree, so they are not part of it.
  Do not commit them.

- This means combination 3 does not reproduce DMI's own runs bit for bit.
  DMI's CICE changes are a large one in `ice_calendar.F90`, small ones in
  `icepack_therm_vertical.F90`, `icepack_therm_shared.F90`,
  `ice_forcing.F90` and the two drivers, and a DMI-only
  `ice_relaxcon.F90`. Treat "unchanged DMI results" as a test that has to
  be run at DMI, not here.
- Keep it that way: changes in CICE 6 should be few, general, and
  offerable to the CICE Consortium.

TODO: confirm that the public DMI coupler is the same as the version DMI
runs. If not, give the folder of the right version here.

## What is known

From reading the code. Nothing has been compiled or run yet, so check
these points before relying on them.

- NERSC HYCOM: `hycom/RELO/HYCOM_NERSC_src_v2.3/`.
- NERSC CICE: `cice/Release-5.1/`, with the coupling in `drivers/esmf/`.
- `mod_hycom.F90` has two versions of `HYCOM_Init`:
  - with `USE_ESMF4` or `NERSC_USE_ESMF`: the old ESMF interface;
  - without them: MPI communicator, start time, end time and pointer
    file. This looks like the one the DMI cap (`hycom_cap.F90`) calls.
- CICE 6 already has the driver `cicecore/drivers/nuopc/dmi`.

### NERSC's HYCOM v2.3 already carries the DMI interface

This is the main finding so far. Combination 3 is mostly a build-system
job, not a port of code.

- `HYCOM_NERSC_src_v2.3/` has the same `USE_NUOPC_CESMBETA` and
  `DMI_CICE_COUPLED` blocks as `DMI_mods/HYCOM-src/`, in the same places
  and with the same bodies. NERSC only widens some guards with
  `NERSC_USE_ESMF`. Files: `mod_hycom.F90`, `mod_momtum.F90`,
  `mod_cb_arrays.F90`, `geopar.F90`, `thermf.F90`, `blkdat.F90`,
  `mxkprf.F90`, `diapfl.F90`.
- Every variable that `mod_cb_arrays_nuopc_glue.F90` re-exports exists in
  NERSC's `mod_cb_arrays.F90`: `si_c si_h si_t si_u si_v si_tx si_ty`,
  `dhde dhdn`, `uml vml tml sml sshm frzh`, `icefrq icpfrq`,
  `tfrz_0 tfrz_s`, `pcp_fact`, `ltripolar`, `qonem`, `thkfrz`.
- NERSC's `Makefile` already has the `esmf:` target, which builds the
  objects without linking. DMI's build runs that target and then `ar`s
  the objects into `libhycom_<compiler>.a`. The same route works here.
- `Makefile.NUOPC` also exists in `HYCOM_NERSC_src_v2.3/`, but it is the
  Navy `CONFIG_NUOPC` variant and expects a different directory layout.
  Leave it alone; use `make esmf`.
- DMI's CPP flags for the coupled HYCOM come from
  `DMI_mods/HYCOM-src/Make_DMI_hycom.csh`:
  `-DUSE_NUOPC_CESMBETA -DDMI_CICE_COUPLED -DDMI`, on top of the usual
  `-DREAL8 -DMPI -DSERIAL_IO -DNAN2003 -DTIMER -DRELO`, the equation of
  state flags, and DMI-only extras (`-DMASSLESS_1MM -DHYBGEN_DENFIX
  -DRDNEST_MASK -DLATBDT_NPLINE3 -DKAPPAF_CENTERED`). The NERSC build
  must not take the DMI-only extras over without asking.

None of this has been compiled. It is read from the code only.
- Atmospheric forcing: NERSC's HYCOM sends it to CICE. The DMI caps do
  not; at DMI, CICE 6 reads it from files (`atm_data_type = 'hycom'`).
  See "Atmospheric forcing" below.
- NERSC changed CICE 5.1 in `ice_flux.F90` and `ice_transport_driver.F90`
  (`IA_DRIFT`). `ice_history.F90`, `ice_history_shared.F90` and
  `ice_atmo.F90` may also have changes.
- `IA_DRIFT` = ice algae drift, for runs with the ECOSMO ecosystem model
  (needs `COMPILE_BIOMODEL=yes`). HYCOM sends six ice algae variables to
  CICE (ialg, idet, ino3, inh4, ipho, isil), CICE moves them with the
  ice as tracers, and sends them back. It has nothing to do with the ice
  drift itself. Needed later, now on hold, see "Ice algae drift".

### Exchanged fields

NERSC, HYCOM to CICE:
sst, sss, ssu, ssv, ssh, ssfi, mlt, ss_tltx, ss_tlty, and the atmosphere:
tair, uair, vair, zair, pott, Qair, rhoair, swvdr, swvdf, swidr, swidf,
flw, rrate, srate

NERSC, CICE to HYCOM:
sic, sitx, sity, siqs, sifh, sifs, sifw, sit, sih, siu, siv

DMI, HYCOM to CICE:
sea_surface_temperature, sea_surface_salinity, sea_surface_slope_zonal,
sea_surface_slope_merid, ocn_current_zonal, ocn_current_merid,
freezing_melting_potential, mixed_layer_depth

DMI, CICE to HYCOM:
sea_ice_fraction, stress_on_ocn_ice_zonal, stress_on_ocn_ice_merid,
sea_ice_temperature, mean_sw_pen_to_ocn, mean_fresh_water_to_ocean_rate,
mean_salt_rate, net_heat_flx_to_ocn, mean_ice_volume, mean_snow_volume,
ice_salinity

NERSC receives ice velocity (siu, siv) in HYCOM; the DMI list has none.
Check whether anything in NERSC's HYCOM needs it.

## Initial state (decided)

Start with a cold start. CICE 5.1 restart files are not used and need not
be converted. Do not spend time on that.

- CICE 6: `runtype = 'initial'`, `ice_ic = 'internal'` (ice from latitude
  and SST, the same idea as `'default'` in CICE 5.1), or `'none'` for no
  ice. NERSC already has a cold start namelist for CICE 5.1, `ice_in.0`.
- The initial ice depends on SST. Check in which order things happen:
  has CICE received SST from HYCOM when it makes the initial ice?
- HYCOM: cold start from climatology (`iniflg = 2`) as in existing NERSC
  experiments. TODO: or start from an existing HYCOM restart?
- For the comparison, run the existing system from a cold start too, for
  the same dates. The first weeks show the adjustment from the initial
  state, not only differences between the models.
- Restart within the new system must work: CICE 6 must write and read its
  own restart files.
- Calendar: `use_leap_years` is false by default in CICE 6. HYCOM and CICE
  must use the same calendar, also for the dates in file names.

## Atmospheric forcing (decided)

In the NERSC version, HYCOM sends the same 14 atmospheric fields to CICE 6
through NUOPC as it now sends to CICE 5.1 through ESMF. Both models then
use the same forcing at the same time.

| Field | Value sent (from `Export_ESMF` in `mod_hycom.F90`) | CICE variable |
|---|---|---|
| tair | air temperature, K (the unit attribute wrongly says C) | Tair |
| pott | same as tair, K | potT |
| zair | 10 m, constant | zlvl |
| uair, vair | wind along model x and y, m/s, at cell centres | uatm, vatm |
| Qair | vapour mixing ratio, kg/kg | Qa |
| rhoair | air density from pressure, tair and Qair, kg/m3 | rhoa |
| swvdr | all downward shortwave, W/m2, before albedo | swvdr |
| swvdf, swidr, swidf | 0 | swvdf, swidr, swidf |
| flw | downward longwave, W/m2 | flw |
| rrate | precipitation if tair >= 0 C, else 0, kg/m2/s | frain |
| srate | precipitation if tair < 0 C, else 0, kg/m2/s | fsnow |

- Send exactly these values. Changes, such as splitting the shortwave into
  four parts, are a separate question for later.
- Keep one calculation of the fields in HYCOM, used by both couplings.
- Extend the caps with these fields behind an option (for example
  `atm_from_ocean`), so that DMI can keep reading the forcing in CICE.
  The option is off by default; NERSC switches it on.
- All fields must have values before CICE's first time step, also after a
  restart.
- CICE must not overwrite them. In the CICE 6 driver `nuopc/dmi`,
  `get_forcing_atmo` is called in both `CICE_InitMod.F90` and
  `CICE_RunMod.F90` unless `coupled` is defined.
  Note that the driver uses two separate macros, and DMI defines only one
  of them. `CICE_DMI` turns the coupled behaviour on: no time loop in
  `CICE_RunMod.F90`, no `get_forcing_ocn`. `coupled` is a second, finer
  switch that also removes `get_forcing_atmo`. DMI builds with
  `-DCICE_DMI` and without `coupled`, which is why CICE reads the
  atmosphere from files there. NERSC needs both.
  Setting `atm_data_type = 'default'` is not enough: `get_forcing_atmo`
  still calls `prepare_forcing`, which computes swvdr, swvdf, swidr and
  swidf from `fsw`, and also changes potT, zlvl, frain and fsnow. The
  shortwave from HYCOM would then be lost, probably without an error.
  NERSC's CICE 5.1 build defines `coupled`, which skips this call. In
  CICE 6 `coupled` is only used in the `nuopc/dmi` driver. Check what
  else `prepare_forcing` sets that is then missing, such as `wind`. It was
  not found in NERSC's ESMF driver either, so check where CICE 5.1
  gets it. The wind from HYCOM is already along the model axes and must
  not be rotated again (`rotate_wind`).
- Test: write out all 14 fields as received by CICE 5.1 and by CICE 6 for
  the same times. They must be identical, apart from rounding.
  This test still holds even though the two systems never give the same
  result. It compares what arrives at the ice model, not what the ice
  model does with it, so run it on the first coupling step, before the
  two systems have had time to drift apart.

## Ice algae drift, `IA_DRIFT` (needed, but ON HOLD)

**Wait for the biological modeller.** Do not write or change any ice algae
code until I say that the questions below are answered. The rest of the
project does not wait for this.

Until then:
- Leave the existing `IA_DRIFT` code as it is, also if it looks wrong.
- Design the caps so that more fields can be added later in both
  directions without changing the existing ones.
- You may read the code and add findings to the list of questions.

Questions for the biological modeller:
1. Which version is right: `develop` or `IAdrift_operational`?
2. Are the six variables per ice area or per grid cell area?
3. The transport in CICE 5.1 does not seem to conserve the algae with more
   than one ice category (see below). Is that known or intended? Should
   the new code reproduce it or conserve?
4. What should happen to algae and nutrients when the ice melts, when new
   ice forms, and when ice ridges?
5. Are the same six variables needed with HYCOM v2.3 and its FABM/ECOSMO
   version?
6. Which test case and results can be used to check the new code?

What is known so far, and the work when it starts:

Now it exists only for HYCOM 2.2.98 with CICE 5.1. It must be moved to
HYCOM v2.3 and to CICE 6. Neither `develop` nor `IAdrift_operational`
(585dab1, 2026-01-13) has it for v2.3; other branches were not checked.
List the differences between the two branches for question 1.

Existing code to start from:
- HYCOM 2.2.98 (`src_2.2.98ZA-07Tsig0-i-sm-sse_relo_mpi`): `mod_hycom.F`
  (export, import, first call), `mod_hycom_fabm.F90` (`ia_tracer` and
  `fabm_surface_state`, both time levels), `restart.F`.
- CICE 5.1: `ice_flux.F90`, `ice_transport_driver.F90`, and in
  `drivers/esmf/`: `cice_comp_esmf.F90`, `CICE_RunMod.F90`.

Each coupling step, HYCOM sends ialg, idet (mg C/m2), ino3, inh4
(mmol N/m2), ipho (mmol P/m2) and isil (mmol Si/m2). CICE moves them with
the ice and sends the same six fields back.

Work:
1. Move the HYCOM part to v2.3 (`mod_hycom.F90`, `mod_hycom_fabm.F90`,
   `mod_restart.F90`). Test it first with the existing ESMF coupling and
   CICE 5.1. This gives a reference with the same HYCOM.
2. Add the six fields to the caps, in both directions, behind an option
   that is off by default.
3. Add the transport in CICE 6. Give me two alternatives in the plan:
   a copy of the CICE 5.1 method in `ice_transport_driver.F90`, or
   regular area tracers in Icepack/CICE (as first-year ice area, `tr_FY`).
   Say what each means for ridging, melting, restart and updating CICE.
4. Everything must also compile and run with `IA_DRIFT` off, and without
   FABM, with unchanged results.

Check conservation before copying the method. In CICE 5.1,
`state_to_tracers` sets each category to C x a(n) / A, and
`tracers_to_state` adds the categories up, while the transport conserves
tracer x area in each category. By hand calculation this conserves with
one ice category, but not with several. Show this with a small test, and
use it to answer question 3.
Also find out whether the values are per ice area or per grid cell area,
and what happens to the algae where all ice melts.

Tests: no ice movement gives the same fields back; the total amount is
conserved in a closed domain; a restart gives identical results.

## How to work

- Do not change code until I have approved a plan.
- Work on a new git branch. Do not push.
- After every change to shared code (HYCOM, scripts, build files), build
  the existing system too and check that its results are unchanged. Aim
  for bit-for-bit identical; explain any difference.
- Make small changes that can be built and tested one at a time.
- Never change units, signs or grid points of a field without showing me
  the old and the new definition.
- Say clearly what has been tested and what has only been read.
- Do not submit jobs on the HPC system without asking.

## Steps

1. Compare DMI's and NERSC's HYCOM and list every difference, with a
   short explanation of each.
2. Compare the coupling fields: meaning, unit, sign, grid point and
   averaging, on both sides.
3. List the code that is only active with `NERSC_USE_ESMF`, and what is
   lost when it is switched off.
4. Write a plan and stop for my approval. Include the folder layout, the
   compile switch, and how an experiment selects one of the systems.
5. Build and run the existing system for a short test period and save the
   results as reference, before changing anything. Do this for both
   combination 1 and combination 2.
6. Build NERSC's HYCOM as a library without `USE_ESMF4` and
   `NERSC_USE_ESMF`. Link it with the DMI coupler and CICE 6. Report what
   fails before fixing it. This is the step where the reading above gets
   checked, so report the first failures in full before changing code.
7. Make a short technical run on a small grid, with CICE 6 reading its own
   forcing, as at DMI. This only shows that the coupling works.
8. Add the 14 atmospheric fields from HYCOM and test them as described
   under "Atmospheric forcing".
9. Test restart of the new system: from the same cold start, one run of
   two days must equal two runs of one day.
10. Compare with the existing system, both from a cold start and for the
    same period: ice concentration, thickness, SST, SSS, surface stress,
    heat and salt fluxes.
    Combinations 1 and 2 will never give the same result as combination
    3. It is a different ice model, a different coupler and a different
    set of exchanged fields. The comparison is there to show that the new
    system is plausible and has no obvious error, not to make the two
    agree. Do not tune anything to close a gap, and do not report a
    difference as a fault without a reason beyond the difference itself.
11. Add the NERSC features one at a time: nesting, rivers, FABM. Ice algae
    drift comes last, and only when it is no longer on hold.
12. Extend the NERSC compile and run scripts and the documentation so
    that they support both systems.

## Decisions for me

- Ice algae drift: on hold, waiting for the biological modeller.
- The coupler repository has no licence file. As it is shared, it needs
  one before NERSC's repository depends on it. TODO: after agreement with
  DMI and the other contributors.
- Should the shared coupler keep its present name and place, or move, for
  example to an organisation account? TODO

## Practical

### Toolchain on the local Linux box (tested)

Take the toolchain from `esmf.mk`, not from the directory name.

    export ESMFMKFILE=~/git_repo/ESMF/esmf-8.9.1/lib/libO/\
    Linux.gfortran.64.openmpi.default/esmf.mk

- `ESMF_F90COMPILER` is `mpif90`, which here is
  `/opt/intel/oneapi/mpi/2021.18/bin/mpif90`, wrapping gfortran 13.3.0.
  `mpicc` and `mpicxx` come from the same place. `mpifort` does not
  exist.
- The directory says `openmpi` and `esmf.mk` says `ESMF_COMM=openmpi`,
  but ESMF was in fact built with Intel MPI 2021.18: `build.log` gives
  "Location of the Fortran compiler: /opt/intel/oneapi/mpi/..." and
  there is no OpenMPI on the machine. The name is only a label. HYCOM,
  CICE 6 and the coupler must all be built with this same `mpif90`, or
  the MPI symbols will not match.
- netCDF is the system one, `/usr`, with `nf-config` and `nc-config`.
- Checked by compiling and running a small ESMF program on two ranks:
  `ESMF_Initialize`, `ESMF_VMGet` and `ESMF_Finalize` all work.
  This is the only thing that has been compiled so far.
- NERSC has a config with a matching name, `Linux.gfortran.openmpi_cice`,
  but `compile_model.sh` would reach it through `-m openmpi`, and it has
  not been checked against this toolchain.
### Threading

Runs are threaded: MPI plus OpenMP, not MPI alone. CICE is built with
`ICE_THREADED = true`, which adds `-fopenmp` to `FFLAGS`, `CFLAGS` and
`LDFLAGS`. HYCOM, CICE 6 and the coupler must agree on this: all three
built with OpenMP, or none. The ESMF build on the local box already uses
`-fopenmp`, so that side is settled.

TODO: how many ranks and how many threads for the test case.

### Betzy is the test machine (decided)

All testing is on Betzy. The local box is only for compiling and for
small technical runs; DMI's Boreas is where DMI tests its own side.

Betzy: AMD EPYC 7742, 128 cores per node, Slurm (`sbatch`, `squeue`),
Lmod, project `nn9481k`.

What is already there for Betzy:

- NERSC HYCOM: `hycom/RELO/config/Linux.betzy.ifort_cice.V23` and
  `.V22`, reached by `compile_model.sh`, which detects Betzy from the
  domain name and takes ESMF from `${EBROOTESMF}`.
- CICE 6: `configuration/scripts/machines/env.betzy_intel` and
  `Macros.betzy_intel`, already in clean `CICE_BASIC`, pointing at
  project `nn9481k`. Modules `intel/2025b` and
  `netCDF-Fortran/4.6.2-iimpi-2025b`. Compilers `mpiifx` and `mpiicx`.
  OpenMP through `-qopenmp`.

### Environment files for combination 3 (written, not yet compiled)

The existing Betzy files could not be used as they are, because the two
halves use different Intel compilers. CICE 6's Betzy file uses the new
`ifx` and `icx`; NERSC's HYCOM Betzy config uses `mpifort` with flags
from the old `ifort`, `-tpp7 -xW -vec_report0`, which `ifx` rejects.
That is harmless for combinations 1 and 2, where HYCOM and CICE 5.1 are
both built the old way, but combination 3 links HYCOM, CICE 6, the
coupler and ESMF into one executable, so all four must be one compiler
and one MPI.

So there is now a matched set, all new files. Nothing existing was
changed, so combinations 1 and 2 cannot be affected:

| File | Where |
|---|---|
| `Linux.betzy.ifx_nuopc_mpi` | `hycom/RELO/config/`, branch `nuopc-cice6` |
| `Macros.betzy_ifx` | CICE `configuration/scripts/machines/`, branch `CICE6_NERSC` |
| `env.betzy_ifx` | same place and branch |

- Built on `mpiifx` and `mpiicx`, with the same flags on both sides:
  `-fp-model precise -convert big_endian -assume byterecl -ftz
  -traceback -align array64byte -xHost`, plus `-qopenmp`.
- `-r8` is in the HYCOM config only. CICE must not get it: CICE sets its
  own kinds in `ice_kinds_mod`, and `-r8` would silently change them.
- The CICE pair follows CICE's naming, so `./cice.setup -m betzy -e ifx`
  finds it. `cice.setup` builds the name as `${machine}_${envname}`.
- The equation of state is the one experiment-dependent thing in an
  otherwise experiment-independent build. It is `OCN_SIG` and `OCN_EOS`
  in the HYCOM config, overridable, defaulting to sigma-0 and 7 term as
  in `Linux.betzy.ifort_cice.V23`. `compile_hycom_cice_nuopc.sh` should pass it in
  and name the build directory after it, so several can stand together.
- Not syntax-checked: there is no `csh` or `tcsh` on the local box, so
  `env.betzy_ifx` has not been parsed by the shell that will run it.
  Check it first on Betzy with `cice.setup`.

### ESMF on Betzy

**`ESMF/8.9.0-intel-2025b`** (decided). It is in `env.betzy_ifx`, so
nothing has to be built. It is the only ESMF module on Betzy on the
same toolchain as the other two: `intel/2025b` is the Intel compilers
with Intel MPI, the same `iimpi-2025b` that netCDF-Fortran is built on.
8.9.0 is well past 7, so NUOPC is in it.

The others on Betzy must not be used here. `ESMF/8.3.0-iomkl-2022a` is
Intel compilers with **OpenMPI**, and it is loaded by default on at
least one account, so the `module purge` in `env.betzy_ifx` matters.
`ESMF/8.3.0-intel-2022a` has the right MPI but 2022a compilers. All the
`-foss-` ones are GCC with OpenMPI. A mismatch appears as unresolved
MPI symbols or unreadable `.mod` files at link time, not as a clear
message.

Always read the compiler out of `esmf.mk` rather than trusting a name:
the ESMF on the local box sits in a directory called `openmpi` and was
built with Intel MPI. `compile_hycom_cice_nuopc.sh` prints it.

**Debug:** there is no debug build of the new ESMF on Betzy. The only
ones are `ESMF/8.3.0-{foss,intel}-2022a-debug`, which are old and on
the wrong toolchain. This does not block a normal debug run:
`compile_hycom_cice_nuopc.sh -d` makes HYCOM and CICE debug, and they
link against the optimised ESMF without trouble. Only debugging inside
ESMF itself would need a debug ESMF, and that would mean dropping every
part to 8.3.0 and 2022a compilers, or building ESMF on Betzy as DMI
does on Boreas. Decide that if it comes up; do not mix toolchains.

Betzy is an HPC system, so: do not submit jobs there without asking.
- Test grid and period: TODO. `TP0a1.00/expt_01.0` is the smallest
  region in the repository.
- Must stay the same in the NERSC version: TODO
- Known problems in the coupler: TODO. The README mentions processor
  layouts where HYCOM and CICE do not cover the same domain. A change
  from 2026-10-23 handles empty blocks in CICE; is that solved now?
