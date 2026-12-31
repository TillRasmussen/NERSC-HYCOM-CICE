#!/bin/bash
# Build combination 3: HYCOM 2.3 + CICE 6 + NUOPC coupler.
#
# Unlike compile_model.sh this script is NOT run in an experiment
# directory and does not read EXPT.src or blkdat.input. Nothing in this
# build depends on the domain: HYCOM is built with -DRELO and reads its
# dimensions at run time, CICE 6 reads its grid from ice_in, and the
# coupler has no fixed dimensions. One build therefore serves every
# region and experiment.
#
# HYCOM and CICE 6 are built as libraries, libhycom_<compiler>.a and
# libcice_<compiler>.a, and the coupler links them into
# hycom_cice_nuopc. ESMF is NOT built here: on Betzy it is a module.
#
# Combinations 1 and 2 (CICE 5.1, ESMF) are untouched by this script.
# They are still built by compile_model.sh in an experiment directory.

set -u

usage="
   Build HYCOM 2.3 + CICE 6 + NUOPC coupler (combination 3).

   Usage:
      $(basename "$0") [options] <compiler> [HYCOM] [CICE]

   arguments:
      compiler : ifx (Betzy), or gfortran on a generic Linux box.
                 Picks the config files:
                    hycom/RELO/config/Linux.<site>.<compiler>_nuopc_mpi
                    CICE  .../machines/{env,Macros}.<site>_<compiler>

      HYCOM, CICE : which libraries to (re)build. Case does not matter.
                 Default is both. The coupler is ALWAYS relinked, so
                 '$(basename "$0") ifx CICE' rebuilds CICE only and
                 relinks against the libhycom.a that is already there.

   options:
      -u        : refresh the HYCOM source in the build dir from the
                  repository. Without it, local edits in the build dir
                  are kept, as in compile_model.sh.
      -d        : debug build.
      -j N      : parallel make jobs (default 8).
      -s SIGVER : equation of state, 1..8, as SIGVER in EXPT.src.
                  Default 1 (sigma-0, 7 term), as in
                  Linux.betzy.ifort_cice.V23. The build directory is
                  named after it, so several can stand side by side.
      -t        : no OpenMP. Default is threaded. HYCOM, CICE and the
                  coupler must agree, so this applies to all of them.
      -b DIR    : build directory (default \$NHCROOT/build_nuopc).
      -h        : this message.

   environment:
      ESMFMKFILE   path to esmf.mk. Normally set by the ESMF module, or
                   derived from EBROOTESMF. Must be ESMF 8 or later and
                   built with the SAME compiler and MPI as used here.
      CICE6_DIR    CICE 6 checkout, branch CICE6_NERSC.
      COUPLER_DIR  DMI_HYCOM_CICE checkout.
                   Both are guessed if not set, see below.

   Modules are NOT loaded by this script. The CICE environment file is
   csh and this is bash, so loading them here would mean keeping two
   copies of the same list. Load them first, then run this. On Betzy:
      module load intel/2025b
      module load netCDF-Fortran/4.6.2-iimpi-2025b
      module load ESMF/<version>        # see env.betzy_ifx
"

# ---------------------------------------------------------------------
# Where things are
# ---------------------------------------------------------------------
BINDIR=$(cd "$(dirname "$0")" && pwd)
: "${NHCROOT:=$(cd "${BINDIR}/.." && pwd)}"
export NHCROOT

# ---------------------------------------------------------------------
# Options
# ---------------------------------------------------------------------
update=""
debug=""
jobs=8
sigver=1
threaded="true"
builddir=""

while getopts ":udj:s:tb:h" opt ; do
   case $opt in
      u) update="update" ;;
      d) debug="debug" ;;
      j) jobs=$OPTARG ;;
      s) sigver=$OPTARG ;;
      t) threaded="false" ;;
      b) builddir=$OPTARG ;;
      h) echo "$usage" ; exit 0 ;;
      \?) echo "$usage" ; echo "Error: unknown option -$OPTARG" ; exit 1 ;;
      :) echo "$usage" ; echo "Error: -$OPTARG needs an argument" ; exit 1 ;;
   esac
done
shift $((OPTIND-1))

if [ $# -lt 1 ] ; then
   echo "$usage"
   echo "Error: need a compiler"
   exit 1
fi
compiler=$1 ; shift

# --- which libraries to build. Default both. The link always happens.
do_hycom=0
do_cice=0
if [ $# -eq 0 ] ; then
   do_hycom=1
   do_cice=1
else
   for a in "$@" ; do
      case $(echo "$a" | tr '[:upper:]' '[:lower:]') in
         hycom) do_hycom=1 ;;
         cice)  do_cice=1  ;;
         esmf)
            echo "Error: this script does not build ESMF."
            echo "  On Betzy ESMF is a module. Load it and set ESMFMKFILE."
            exit 1 ;;
         *) echo "$usage" ; echo "Error: unknown component '$a'" ; exit 1 ;;
      esac
   done
fi

# ---------------------------------------------------------------------
# Site, the same way compile_model.sh deduces it
# ---------------------------------------------------------------------
hostnamed=$(hostname -d 2>/dev/null || true)
if [ "${hostnamed:0:5}" == "betzy" ] ; then
   SITE="betzy"
elif [ "${hostnamed:0:4}" == "fram" ] ; then
   SITE="fram"
else
   SITE="${NUOPC_SITE:-}"
   if [ -z "$SITE" ] ; then
      echo "Error: unknown site, 'hostname -d' gives '${hostnamed}'."
      echo "  Set NUOPC_SITE to the name used in the config file names."
      exit 1
   fi
fi

ARCH="Linux.${SITE}.${compiler}_nuopc"
TYPE="mpi"
CICE_ENV="${SITE}_${compiler}"

# ---------------------------------------------------------------------
# Equation of state. The one experiment-dependent thing in an
# otherwise experiment-independent build, so the build dir is named
# after it. Same table as compile_model.sh.
# ---------------------------------------------------------------------
case $sigver in
   1) TERMS=7  ; MYTHFLAG=0 ;;
   2) TERMS=7  ; MYTHFLAG=2 ;;
   3) TERMS=9  ; MYTHFLAG=0 ;;
   4) TERMS=9  ; MYTHFLAG=2 ;;
   5) TERMS=17 ; MYTHFLAG=0 ;;
   6) TERMS=17 ; MYTHFLAG=2 ;;
   7) TERMS=12 ; MYTHFLAG=0 ;;
   8) TERMS=12 ; MYTHFLAG=2 ;;
   *) echo "Error: SIGVER=$sigver, must be 1..8" ; exit 1 ;;
esac
OCN_SIG="-DEOS_SIG${MYTHFLAG}"
OCN_EOS="-DEOS_${TERMS}T"

# ---------------------------------------------------------------------
# Build directory
# ---------------------------------------------------------------------
tag="${SITE}.${compiler}.sig${MYTHFLAG}_${TERMS}t"
[ "$threaded" == "false" ] && tag="${tag}.nothread"
[ -n "$debug" ]            && tag="${tag}.debug"

[ -z "$builddir" ] && builddir="${NHCROOT}/build_nuopc"
BUILD="${builddir}/${tag}"

HYCOM_SRC="${NHCROOT}/hycom/RELO/HYCOM_NERSC_src_v2.3"
HYCOM_CFG="${NHCROOT}/hycom/RELO/config"
HYCOM_BLD="${BUILD}/hycom"
HYCOM_LIB="${BUILD}/lib/hycom"
CICE_OBJ="${BUILD}/cice"
CICE_LIB="${CICE_OBJ}"
CPL_BLD="${BUILD}/coupler"
EXEDIR="${BUILD}/bin"

HC_FILE="hycom_${compiler}"
CICE_FILE="cice_${compiler}"

# --- CICE 6 and coupler checkouts. Guessed if not given.
# --- CICE 6 must be the CICE6_NERSC branch, which carries the betzy_ifx
# --- machine files. CICE6_NERSC/CICE is a git worktree of it.
# --- CICE_BASIC/CICE is deliberately NOT in this list: that checkout is
# --- on main and has no betzy_ifx, so it would only fail later with a
# --- confusing "no Macros" message.
: "${CICE6_DIR:=}"
if [ -z "$CICE6_DIR" ] ; then
   for d in "${NHCROOT}/cice/CICE6" "${NHCROOT}/../CICE6_NERSC/CICE" ; do
      [ -d "$d/cicecore" ] && CICE6_DIR=$(cd "$d" && pwd) && break
   done
fi
: "${COUPLER_DIR:=}"
if [ -z "$COUPLER_DIR" ] ; then
   for d in "${NHCROOT}/coupler/DMI_HYCOM_CICE" "${NHCROOT}/../DMI_HYCOM_CICE" ; do
      [ -f "$d/hycom_cap.F90" ] && COUPLER_DIR=$(cd "$d" && pwd) && break
   done
fi

echo "=========================================================="
echo " compile_hycom_cice_nuopc.sh : HYCOM 2.3 + CICE 6 + NUOPC"
echo "=========================================================="
echo " site         : $SITE"
echo " compiler     : $compiler"
echo " HYCOM config : ${HYCOM_CFG}/${ARCH}_${TYPE}"
echo " CICE  config : ${CICE_ENV}"
echo " eq. of state : SIGVER=$sigver -> $OCN_SIG $OCN_EOS"
echo " threaded     : $threaded"
echo " debug        : ${debug:-no}"
echo " build        : $BUILD"
echo " CICE6_DIR    : ${CICE6_DIR:-NOT FOUND}"
echo " COUPLER_DIR  : ${COUPLER_DIR:-NOT FOUND}"
echo " build HYCOM  : $do_hycom"
echo " build CICE   : $do_cice"
echo " link         : always"
echo "=========================================================="

# ---------------------------------------------------------------------
# Checks before anything is built, so failures come early
# ---------------------------------------------------------------------
fail=0
if [ ! -f "${HYCOM_CFG}/${ARCH}_${TYPE}" ] ; then
   echo "Error: no HYCOM config ${HYCOM_CFG}/${ARCH}_${TYPE}"
   fail=1
fi
if [ -z "${CICE6_DIR}" ] ; then
   echo "Error: CICE 6 not found. Set CICE6_DIR to the checkout"
   echo "  (branch CICE6_NERSC)."
   fail=1
elif [ ! -f "${CICE6_DIR}/configuration/scripts/machines/Macros.${CICE_ENV}" ] ; then
   echo "Error: no CICE macros Macros.${CICE_ENV} in"
   echo "  ${CICE6_DIR}/configuration/scripts/machines/"
   fail=1
fi
if [ ! -d "${CICE6_DIR}/cicecore/drivers/nuopc/dmi" ] 2>/dev/null ; then
   echo "Error: CICE 6 has no nuopc/dmi driver in ${CICE6_DIR}"
   fail=1
fi
if [ -z "${COUPLER_DIR}" ] ; then
   echo "Error: coupler not found. Set COUPLER_DIR to the"
   echo "  DMI_HYCOM_CICE checkout."
   fail=1
fi

# --- ESMF. Needed for the link, so check it even when only a library
# --- is rebuilt.
if [ -z "${ESMFMKFILE:-}" ] && [ -n "${EBROOTESMF:-}" ] ; then
   cand=$(find "${EBROOTESMF}" -maxdepth 3 -name esmf.mk -print 2>/dev/null | head -1)
   [ -n "$cand" ] && export ESMFMKFILE="$cand"
fi
if [ -z "${ESMFMKFILE:-}" ] ; then
   echo "Error: ESMFMKFILE is not set and could not be derived."
   echo "  Load the ESMF module, or set ESMFMKFILE to an esmf.mk."
   fail=1
elif [ ! -f "${ESMFMKFILE}" ] ; then
   echo "Error: ESMFMKFILE=${ESMFMKFILE} does not exist"
   fail=1
else
   esmf_fc=$(grep -m1 '^ESMF_F90COMPILER=' "${ESMFMKFILE}" | cut -d= -f2-)
   esmf_ver=$(grep -m1 '^ESMF_VERSION_STRING=' "${ESMFMKFILE}" | cut -d= -f2-)
   echo " ESMFMKFILE   : ${ESMFMKFILE}"
   echo "   version    : ${esmf_ver:-unknown}"
   echo "   compiler   : ${esmf_fc:-unknown}"
   echo "   NOTE: the directory name can lie about which MPI was used."
   echo "         What counts is the compiler above. It must be the"
   echo "         same one that builds HYCOM and CICE here."
fi
[ $fail -ne 0 ] && exit 2

mkdir -p "${BUILD}" "${EXEDIR}" || exit 2

# ---------------------------------------------------------------------
# 1. HYCOM -> libhycom_<compiler>.a
# ---------------------------------------------------------------------
if [ $do_hycom -eq 1 ] ; then
   echo
   echo "--- 1/3  HYCOM --------------------------------------------"

   if [ ! -d "${HYCOM_BLD}/src" ] ; then
      echo "Setting up ${HYCOM_BLD} from ${HYCOM_SRC}"
      mkdir -p "${HYCOM_BLD}/src" "${HYCOM_BLD}/config" || exit 3
      rsync -avhL "${HYCOM_SRC}/" "${HYCOM_BLD}/src/"    || exit 3
      rsync -avhL "${HYCOM_CFG}/" "${HYCOM_BLD}/config/" || exit 3
   elif [ "$update" == "update" ] ; then
      echo "Refreshing ${HYCOM_BLD} from ${HYCOM_SRC}"
      rsync -avhL "${HYCOM_SRC}/" "${HYCOM_BLD}/src/"    || exit 3
      rsync -avhL "${HYCOM_CFG}/" "${HYCOM_BLD}/config/" || exit 3
   else
      echo "Using the code already in ${HYCOM_BLD}/src [not updated]"
   fi

   cd "${HYCOM_BLD}/src" || exit 3

   # --- the Makefile includes this unconditionally; it may be empty
   touch ./hycom_feature_flags

   # --- stale objects from a previous target would be archived too
   rm -f ./*.o ./*.mod ./*.a

   # --- target 'nuopc' = MODS minus mod_esmf_utils.o, plus OBJS.
   # --- mod_esmf_utils.F90 always uses ESMF and cannot compile
   # --- against ESMF 8 when NERSC_USE_ESMF is unset. Nothing in this
   # --- build needs it.
   make -j "${jobs}" nuopc \
        ARCH="${ARCH}" TYPE="${TYPE}" \
        OCN_SIG="${OCN_SIG}" OCN_EOS="${OCN_EOS}" \
        THREADED="${threaded}" \
      || { echo "FAILED: HYCOM" ; exit 3 ; }

   mkdir -p "${HYCOM_LIB}" || exit 3
   rm -f "${HYCOM_LIB}/lib${HC_FILE}.a"
   ar -ru "${HYCOM_LIB}/lib${HC_FILE}.a" ./*.o || { echo "FAILED: ar HYCOM" ; exit 3 ; }
   ranlib "${HYCOM_LIB}/lib${HC_FILE}.a"
   # --- the coupler does -I$(HYCOM_LIB), so the .mod files must sit
   # --- next to the library
   cp -p ./*.mod "${HYCOM_LIB}/" 2>/dev/null
   echo "HYCOM ok: ${HYCOM_LIB}/lib${HC_FILE}.a"
fi

# ---------------------------------------------------------------------
# 2. CICE 6 -> libcice_<compiler>.a
# ---------------------------------------------------------------------
if [ $do_cice -eq 1 ] ; then
   echo
   echo "--- 2/3  CICE 6 -------------------------------------------"

   ICE_SANDBOX="${CICE6_DIR}"
   ICE_SCRIPTS="${ICE_SANDBOX}/configuration/scripts"
   MACFILE="${ICE_SCRIPTS}/machines/Macros.${CICE_ENV}"

   # --- CPP defines.
   # --- CICE_DMI  : the coupled build. No time loop in CICE_RunMod,
   # ---             no get_forcing_ocn. This is what DMI sets.
   # --- 'coupled' : a second, finer switch that ALSO removes
   # ---             get_forcing_atmo. NOT set yet: for now CICE reads
   # ---             its own atmospheric forcing from files, as at DMI.
   # ---             It gets set when the 14 atmospheric fields are
   # ---             sent from HYCOM (atm_from_ocean), step 8.
   ICE_CPPDEFS="-DFORTRANUNDERSCORE -Dncdf -DCICE_DMI"

   export ICE_CPPDEFS
   export IO_TYPE="netcdf"
   export ICE_COMMDIR="mpi"
   export ICE_THREADED="${threaded}"
   export ICE_BLDDEBUG=$([ -n "$debug" ] && echo "true" || echo "false")

   rm -rf "${CICE_OBJ}"
   mkdir -p "${CICE_OBJ}" || exit 4
   cd "${CICE_OBJ}" || exit 4

   # --- source directories, in order of importance. The nuopc/dmi
   # --- driver must come first so that its CICE_InitMod / CICE_RunMod
   # --- win over the standalone ones.
   cat > Filepath << EOF
${ICE_SANDBOX}/cicecore/drivers/nuopc/dmi
${ICE_SANDBOX}/cicecore/cicedyn/dynamics
${ICE_SANDBOX}/cicecore/cicedyn/general
${ICE_SANDBOX}/cicecore/cicedyn/analysis
${ICE_SANDBOX}/cicecore/cicedyn/infrastructure
${ICE_SANDBOX}/cicecore/cicedyn/infrastructure/io/io_netcdf
${ICE_SANDBOX}/cicecore/cicedyn/infrastructure/comm
${ICE_SANDBOX}/cicecore/shared
${ICE_SANDBOX}/icepack/columnphysics
EOF

   gmake VPFILE=Filepath CPPDEFS="${ICE_CPPDEFS}" \
         -f "${ICE_SCRIPTS}/Makefile" \
         OBJS_DEPGEN="${ICE_SCRIPTS}/makdep.c" MACFILE="${MACFILE}" clean \
      > cice.clean.log 2>&1

   gmake -j "${jobs}" VPFILE=Filepath \
         EXEC="${CICE_LIB}/lib${CICE_FILE}.a" \
         -f "${ICE_SCRIPTS}/Makefile" \
         OBJS_DEPGEN="${ICE_SCRIPTS}/makdep.c" MACFILE="${MACFILE}" \
         libcice \
      2>&1 | tee cice.build.log
   if [ "${PIPESTATUS[0]}" -ne 0 ] ; then
      echo "FAILED: CICE 6, see ${CICE_OBJ}/cice.build.log"
      exit 4
   fi

   # --- CICE.o holds CICE's own main program. The coupler brings its
   # --- own main, so drop it rather than leave two in the link.
   # --- DMI does the same.
   if ar -t "${CICE_LIB}/lib${CICE_FILE}.a" | grep -qx "CICE.o" ; then
      ar -d "${CICE_LIB}/lib${CICE_FILE}.a" CICE.o || exit 4
   fi
   ranlib "${CICE_LIB}/lib${CICE_FILE}.a"
   echo "CICE ok: ${CICE_LIB}/lib${CICE_FILE}.a"
fi

# ---------------------------------------------------------------------
# 3. Coupler. Always linked.
# ---------------------------------------------------------------------
echo
echo "--- 3/3  coupler (always) ---------------------------------"

for lib in "${HYCOM_LIB}/lib${HC_FILE}.a" "${CICE_LIB}/lib${CICE_FILE}.a" ; do
   if [ ! -f "$lib" ] ; then
      echo "Error: $lib is missing."
      echo "  Build it first, e.g. $(basename "$0") ${compiler} HYCOM CICE"
      exit 5
   fi
done

# --- build in a copy, so the coupler checkout stays clean
mkdir -p "${CPL_BLD}" || exit 5
rsync -avhL --exclude='.git' "${COUPLER_DIR}/" "${CPL_BLD}/" > /dev/null || exit 5
cd "${CPL_BLD}" || exit 5

export ESMFMKFILE
export HYCOM_LIB CICE_LIB HC_FILE CICE_FILE

make clean > /dev/null 2>&1
make hycom_cice_nuopc || { echo "FAILED: coupler" ; exit 5 ; }

cp -p hycom_cice_nuopc "${EXEDIR}/hycom_cice_nuopc" || exit 5

echo
echo "=========================================================="
echo " done"
echo "   ${EXEDIR}/hycom_cice_nuopc"
echo "=========================================================="
exit 0
