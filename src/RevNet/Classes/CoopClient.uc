//=============================================================================
// CoopClient.
//
// Single-player code that runs on a client's copy of the map but expects the
// host's set-up. Spawned by the host on its first tick and always relevant, so
// a copy runs on every client.
//
// Weather: Revision's weather (Precipitation) is set up where the map starts
// with a game, the host. Its particles (bGameRelevant, so GameInfo.IsRelevant
// never sees them) would go to every client, thousands a minute, starving the
// connection. This ticks after the precipitators (spawned later), so on the host
// it keeps their new particles off the network; on a client it switches the
// client's weather off.
// ponytail: clients get no rain; set it up on clients too if that is missed.
//=============================================================================
class CoopClient extends Info;

var bool bWeatherOff, bDropsLocal, bSelfLogged;
var float NextBodyCheck;
var string PatchedClasses;  // weapon classes given single-player values here (CoopRules)
var DeusExWeapon Held[128]; // characters' weapons a second ago (DroppedWeapons)
var int HeldCount;
var DeusExDecoration Deco[512]; // things players can move, where they were half a second ago (SettleMoved)
var vector DecoAt[512];
var rotator DecoRot[512];
var byte DecoMoving[512];
var int Decos;
var float NextSettleCheck;
var ThrownProjectile Settled[64]; // grenades and mines whose resting place went out (SettleMoved)
var int NextSettled;
var float NextCameraBodies, NextLaserCheck;
var string HostSwitches;    // the host's game's mode switches (CoopGameInfo.ModeSwitches): "<name>=<value>;..."
var float NextHUDSwitch;

replication
{
	reliable if ( Role==ROLE_Authority )
		HostSwitches;
}

simulated event Tick( float DeltaTime )
{
	local Raindrop Drop;
	local RaindropRing Ring;
	local Precipitator P;
	local PrecipitationZone Rain;
	local DeusExCarcass Body;
	local DeusExDecoration D;

	if ( Level.NetMode==NM_Client && CoopMechPlayer(GetPlayerPawn())!=None )
		CoopMechPlayer(GetPlayerPawn()).WatchFPV();         // (its FPV drone's gun-cam overlay)
	if ( Level.NetMode==NM_Client && HostSwitches!="" && Level.TimeSeconds>=NextHUDSwitch )
	{
		NextHUDSwitch = Level.TimeSeconds + 1.0;
		HUDSwitches();
	}
	if ( Role==ROLE_Authority )
	{
		// The weather's particles are born local: a precipitator spawned after this actor ticks after it, and its
		// drops went out before the loop below reached them. On a client such a drop has no owner, fails twice a
		// tick and cannot be deleted there (playtest 2026-11-20: a 4 GB log of "RevRaindrop ... Raindrop.Tick
		// Accessed None", then a crash).
		if ( !bDropsLocal )
		{
			bDropsLocal = true;
			foreach AllActors( class'PrecipitationZone', Rain )
			{
				if ( Rain.PrecipClass!=None )
					Rain.PrecipClass.default.RemoteRole = ROLE_None;
				if ( Rain.AltPrecipClass!=None )
					Rain.AltPrecipClass.default.RemoteRole = ROLE_None;
				if ( Rain.WaterImpactClass!=None )
					Rain.WaterImpactClass.default.RemoteRole = ROLE_None;
			}
		}
		KeepWeather( Level.TimeSeconds>=NextSettleCheck ); // first: what it spawns stays here (below)
		foreach AllActors( class'Raindrop', Drop )
			Drop.RemoteRole = ROLE_None;
		foreach AllActors( class'RaindropRing', Ring )
			Ring.RemoteRole = ROLE_None;
		foreach AllActors( class'Precipitator', P )
		{
			if ( !P.bNoDelete )
				P.RemoteRole = ROLE_None;
			// A teammate's (KeepWeather has the host's back): off.
			if ( P.bOn && P.Target!=GetPlayerPawn() && !P.IsA('PrecipitationNode') )
				P.TurnOff();
		}
		Turrets();
		Cameras();
		KeepDropped();
		SoberUp( DeltaTime );
		if ( Level.TimeSeconds>=NextLaserCheck )
		{
			NextLaserCheck = Level.TimeSeconds + 1.0;   // (as RevPawnHook's LaserCheckTimer)
			Lasers();
		}
		Grenades();
		Fades();
		if ( Level.TimeSeconds>=NextSettleCheck )
		{
			NextSettleCheck = Level.TimeSeconds + 0.5;
			SettleMoved();
		}
		if ( Level.TimeSeconds>=NextBodyCheck )
		{
			NextBodyCheck = Level.TimeSeconds + 1.0;
			// Bodies stay, as in single-player: under deathmatch rules a body's timer
			// deletes it once no player sees it (in single-player it only spawns flies).
			foreach AllActors( class'DeusExCarcass', Body )
				if ( Body.TimerRate>0 && Body.IsInState('Dead') )
					Body.SetTimer( 0, false );
			DroppedWeapons();
			Starers();
		}
		return;
	}
	// (What this machine's own player is like a few seconds in: the testers' "spawns drunk", 2026-11-20.)
	if ( !bSelfLogged && Level.TimeSeconds>6 && DeusExPlayer(GetPlayerPawn())!=None )
	{
		bSelfLogged = true;
		Log( "RevNetTest: this machine's player at" @ GetPlayerPawn().Location @ "drug" @ DeusExPlayer(GetPlayerPawn()).drugEffectTimer
			@ "poison" @ DeusExPlayer(GetPlayerPawn()).poisonCounter @ "fov" @ GetPlayerPawn().DesiredFOV @ "of" @ GetPlayerPawn().default.DesiredFOV
			@ "health" @ GetPlayerPawn().Health @ "state" @ GetPlayerPawn().GetStateName(), 'RevNet' );
	}
	// Weather here is set up half (a zone starts a precipitator for the local player,
	// the shelter nodes and what the host sent before CoopClient kept it back have no
	// zone): its particles fail every tick. Off: the zones, then what they started.
	if ( !bWeatherOff )
	{
		bWeatherOff = true;
		foreach AllActors( class'PrecipitationZone', Rain )
			Rain.bWeatherActive = false;
		SetTimer( 1.0, true );
	}
	foreach AllActors( class'Precipitator', P )
	{
		if ( P.IsA('PrecipitationNode') )
		{
			if ( !P.IsInState('broken') )
				P.GotoState( 'broken' ); // the node's own state when it has no zone
		}
		else if ( !P.bNoDelete )
			P.Destroy();
	}
	foreach AllActors( class'Raindrop', Drop )
		if ( !Drop.Destroy() )
		{
			// (The host's, which only the host can delete: still and unseen until it does.)
			Drop.Disable( 'Tick' );
			Drop.bHidden = true;
		}
	// Things the host moves (a box carried, thrown, pushed) only go where the host
	// puts them: a copy's own physics would drop a carried box to the floor here.
	foreach AllActors( class'DeusExDecoration', D )
		if ( D.Role==ROLE_DumbProxy && D.Physics!=PHYS_None )
			D.SetPhysics( PHYS_None );
}

// Weather follows one player, the last into its zone (single-player has one): here
// the host's (a client has none, above). A teammate coming or going took the host's
// rain and its sound along: rain falling around the teammate and none around the
// host or, the teammate gone, a precipitator with no target failing every tick.
function KeepWeather( bool bSounds )
{
	local Pawn Host;
	local PrecipitationZone Zone;
	local PrecipitationShelter Shelter;
	local FollowingSound S;
	local bool bZoneSound;
	local int i;

	Host = GetPlayerPawn();
	if ( Host==None )
		return;
	Zone = PrecipitationZone( Host.Region.Zone );
	if ( Zone!=None && !Zone.bWeatherActive )
		Zone = None;
	if ( Zone!=None )
	{
		if ( Zone.PrecipGen==None || !Zone.PrecipGen.bOn || Zone.PrecipGen.Target!=Host )
			Zone.StartPrecipitator( Host );
		if ( Zone.FSound[0]==None )
			Zone.StartSound( Host );
	}
	// (Rain seen through a shelter's windows: its own, it only keeps on for the host.)
	Shelter = PrecipitationShelter( Host.Region.Zone );
	if ( Shelter!=None && Shelter.FirstNode!=None && Shelter.FirstNode.bOn && Shelter.FirstNode.Target!=Host )
		Shelter.FirstNode.TurnOn( Host );
	if ( !bSounds )
		return;
	foreach AllActors( class'FollowingSound', S )
		if ( S.Owner!=Host && !S.IsInState('FadingOut') )
		{
			bZoneSound = false;
			for ( i=0; Zone!=None && i<ArrayCount(Zone.FSound); i++ )
				if ( Zone.FSound[i]==S )
					bZoneSound = true;
			if ( bZoneSound )
				S.FadeIn( Host );
			else
				S.FadeOut();
		}
}

// ----------------------------------------------------------------------
// Host: world rules the deathmatch code changes every tick. This ticks after
// the map's actors (it is spawned later), so it sets up their next tick.
// ----------------------------------------------------------------------

// Drink and drugs wear off in the player's own tick (DeusExPlayer.DrugEffects, from PlayerTick), which the host
// never runs for a client's player: its time there stayed as high as it ever got, travelled with the player, and
// made the client drunk again on every map reached (the testers, 2026-11-20: "spawns drunk"; CoopTestRevisit).
// ponytail: plain seconds, not the faster wearing off an augmentation gives; the client's own count ends it on screen.
function SoberUp( float DeltaTime )
{
	local Pawn P;
	local DeusExPlayer Pl;

	for ( P=Level.PawnList; P!=None; P=P.nextPawn )
	{
		Pl = DeusExPlayer(P);
		if ( Pl!=None && Pl.drugEffectTimer>0 && NetConnection(Pl.Player)!=None )
			Pl.drugEffectTimer = FMax( 0, Pl.drugEffectTimer - DeltaTime );
	}
}

// A weapon dropped in a net game is gone after five seconds (deathmatch's rule, Weapon.DropFrom and BecomePickup:
// bTossedOut, LifeSpan 5); single-player's stays. The testers, 2026-12-12: "if we dropped something and walked
// away the item did disappear ... the combat knife and baton" (CoopTestDropAway, part 3). Picked up again inside
// the five seconds it kept that life in the player's hands.
function KeepDropped()
{
	local Weapon W;

	foreach AllActors( class'Weapon', W )
		if ( W.LifeSpan>0 )
			W.LifeSpan = 0;
}

// Turrets: deathmatch disables one without a "safe target" and only ever aims at
// players. Each gets one, and the target single-player picks: the turret takes it
// as the one it had (between its own deathmatch target checks, every 0.3 s).
function Turrets()
{
	local AutoTurret T;
	local Pawn Nobody;
	local int Side;
	local ComputerSecurity C;

	Nobody = CoopGameInfo(Level.Game).Nobody;
	// A security terminal is no team's: a login gives it the player's team, and the player's own right click then
	// refuses a terminal of its team unless a turret has that very player as its safe target (deathmatch's rule,
	// DeusExPlayer.ParseRightClick): after one player logged in, no other could (playtest 2026-11-20: "That
	// computer already belongs to your team").
	foreach AllActors( class'ComputerSecurity', C )
		C.team = -1;
	foreach AllActors( class'AutoTurret', T )
	{
		// (Nobody too in place of a player a deathmatch screen made its safe target: the turret's own check would
		// switch it off for that player's team not being the turret's.)
		if ( T.safeTarget==None || DeusExPlayer(T.safeTarget)!=None )
			T.safeTarget = Nobody;
		// What it is to the players, for every machine's crosshair (the HUD's own reads team against one player's
		// id: a map turret's 0 was the host's, green there and red for a client whatever it did, playtest
		// 2026-11-15): -1 off (white), 99 it fires at players (red), 98 at their enemies only (CoopAugDisplay: green).
		// (No player's team: the multitool is refused on a turret of the player's own.)
		if ( !T.bActive || T.bDisabled )
			Side = -1;
		else if ( T.bTrackPlayersOnly || !T.bTrackPawnsOnly )
			Side = 99;
		else
			Side = 98;
		T.team = Side;
		if ( T.gun!=None )
			T.gun.team = Side;
		if ( T.bActive && !T.bDisabled )
		{
			T.prevTarget = SinglePlayerTarget( T );
			T.TargetRefreshTime = 0;
		}
	}
}

// AutoTurret.Tick's single-player choice (later loops win, as there).
function Actor SinglePlayerTarget( AutoTurret T )
{
	local Pawn P, Host;
	local ScriptedPawn SP;
	local DeusExDecoration Deco;
	local Actor Target;

	if ( T.gun==None )
		return None;
	Host = GetPlayerPawn();
	// allies and neutrals
	if ( T.bTrackPlayersOnly || !T.bTrackPawnsOnly )
		foreach T.gun.VisibleActors( class'Pawn', P, T.maxRange, T.gun.Location )
			if ( P.bDetectable && !P.bIgnore )
			{
				if ( Human(P)!=None && !Human(P).bRadarCloaked )
				{
					Target = P;
					break;
				}
				else if ( ScriptedPawn(P)!=None && ScriptedPawn(P).GetPawnAllianceType(Host)!=ALLIANCE_Hostile && P.Mass>2 )
				{
					Target = P;
					break;
				}
			}
	if ( !T.bTrackPlayersOnly )
	{
		// everything
		if ( !T.bTrackPawnsOnly )
			foreach T.gun.VisibleActors( class'DeusExDecoration', Deco, T.maxRange, T.gun.Location )
				if ( !Deco.IsA('ElectronicDevices') && !Deco.IsA('AutoTurret') && !Deco.bInvincible && Deco.bDetectable && !Deco.bIgnore )
				{
					Target = Deco;
					break;
				}
		// enemies
		foreach T.gun.VisibleActors( class'ScriptedPawn', SP, T.maxRange, T.gun.Location )
			if ( SP.bDetectable && !SP.bIgnore && SP.GetPawnAllianceType(Host)==ALLIANCE_Hostile && SP.Mass>2 )
			{
				Target = SP;
				break;
			}
	}
	return Target;
}

// Biomod's aug HUD takes "aug tracking or targeting" from the game's settings when it
// starts (AugmentationDisplayWindow.InitWindow): a client has no game there, so it
// would be off whatever the host chose. The host's, by name (only Biomod has it).
simulated function HUDSwitches()
{
	local DeusExRootWindow Root;
	local string V;

	if ( DeusExPlayer(GetPlayerPawn())==None )
		return;
	Root = DeusExRootWindow(DeusExPlayer(GetPlayerPawn()).rootWindow);
	if ( Root==None || Root.hud==None || Root.hud.augDisplay==None )
		return;
	V = class'CoopCustomDifficulty'.static.Get( HostSwitches, "bBioModAugTracking" );
	if ( V!="" && Root.hud.augDisplay.GetPropertyText( "bBioModAugTracking" )!="" && !(Root.hud.augDisplay.GetPropertyText( "bBioModAugTracking" )~=V) )
	{
		Root.hud.augDisplay.SetPropertyText( "bBioModAugTracking", V );
		Log( "RevNet: the aug HUD's tracking from the host's game:" @ V, 'RevNet' );
	}
}

// Cameras spot players under deathmatch rules too, but only single-player sounds
// the alarm: here it does, when single-player would. Single-player's camera also
// looks for bodies while it sees no player (custom difficulty's "see bodies", and
// Realistic); deathmatch's only looks with a player in view: here it does.
function Cameras()
{
	local SecurityCamera Cam;
	local Human Host;
	local bool bBodies;

	if ( Level.TimeSeconds>=NextCameraBodies )
	{
		NextCameraBodies = Level.TimeSeconds + 0.1;
		Host = Human(GetPlayerPawn());
		bBodies = Host!=None;
	}
	foreach AllActors( class'SecurityCamera', Cam )
	{
		if ( Cam.bActive && Cam.bPlayerSeen && !Cam.bEventTriggered && Cam.triggerTimer>=Cam.triggerDelay )
			Cam.TriggerEvent( true );
		else if ( bBodies && Cam.bActive && !Cam.bPlayerSeen && !Cam.bNoAlarm
			&& (Cam.bCDCameraSeeBodies || (Host.CombatDifficulty>=4 && !Host.bCustomDifficulty)) )
			Cam.CheckCarcassVisibility( Host );
	}
}

// Characters on Realistic, or with custom difficulty's "AI see laser", notice a laser
// sight's dot by their face (RevPawnHook.CheckLaserPresence), but only the host's
// (GetPlayerPawn): here another player's, as that does it.
function Lasers()
{
	local LaserSpot Spot;
	local Pawn Shiner;
	local RevPawnHook P;
	local Human Host;
	local vector From;
	local rotator R;
	local float Yaw, Pitch;

	Host = Human(GetPlayerPawn());
	if ( Host==None )
		return;
	foreach AllActors( class'LaserSpot', Spot )
	{
		if ( Spot.Owner==None || Spot.Owner.Owner==None )
			continue;
		Shiner = Pawn(Spot.Owner.Owner.Owner);
		if ( PlayerPawn(Shiner)==None || Shiner==Host )
			continue;
		foreach Spot.RadiusActors( class'RevPawnHook', P, 1200 )
		{
			if ( !P.bReactPresence || !P.bLookingForEnemy || P.bDeleteMe || P.Health<=0 )
				continue;
			if ( !((P.bInCustomDifficulty && P.bCDAISeeLaser) || (!P.bInCustomDifficulty && Host.CombatDifficulty>=4)) )
				continue;
			// (As there: measured from eye height below its middle, about its feet.)
			From = P.Location - vect(0,0,1) * P.BaseEyeHeight;
			if ( VSize(Spot.Location - From) >= (Host.CombatDifficulty + 6) * 25 )
				continue;
			R = rotator(Spot.Location - From);
			Yaw = Abs( P.Rotation.Yaw - R.Yaw ) % 65536;
			Pitch = Abs( P.Rotation.Pitch - R.Pitch ) % 65536;
			if ( Yaw>32767 )
				Yaw -= 65536;
			if ( Pitch>32767 )
				Pitch -= 65536;
			if ( Abs(Yaw)<4096 && Abs(Pitch)<4096 )
			{
				Log( "RevNet:" @ P @ "noticed" @ Shiner.PlayerReplicationInfo.PlayerName $ "'s laser", 'RevNet' );
				P.HandleSighting( Shiner );
			}
		}
	}
}

// A player's proximity grenade: deathmatch lets only other players set it off,
// single-player only characters (heavy ones).
function Grenades()
{
	local ThrownProjectile G;
	local ScriptedPawn SP;

	foreach AllActors( class'ThrownProjectile', G )
		if ( G.bProximityTriggered && G.bArmed && !G.bDisabled && G.skillTime==0 && PlayerPawn(G.Owner)!=None )
			foreach G.RadiusActors( class'ScriptedPawn', SP, G.proxRadius )
				if ( SP.Mass>=40 )
				{
					G.skillTime = 1.0;
					break;
				}
}

// Revision's staring movers (eyes, turrets) given nothing to watch watch the host
// only (GetPlayerPawn): the nearest player standing instead.
function Starers()
{
	local StaringMover M;
	local Pawn P, Best;

	foreach AllActors( class'StaringMover', M )
		if ( !M.bTargetNPCsOnly && (M.ViewTarget==None || PlayerPawn(M.ViewTarget)!=None) )
		{
			Best = None;
			for ( P=Level.PawnList; P!=None; P=P.nextPawn )
				if ( CoopPlayerCore(P)!=None && P.Health>0 && !CoopPlayerCore(P).bDowned
					&& (Best==None || VSize(P.Location - M.Location) < VSize(Best.Location - M.Location)) )
					Best = P;
			if ( Best!=None )
				M.ViewTarget = Best;
		}
}

// A scripted fade (FadeViewTrigger) darkens the host's view only (GetPlayerPawn),
// setting its flash every frame: each frame of one, the same on every other screen.
// (This ticks after the map's actors: the host's flash is this frame's.)
function Fades()
{
	local FadeViewTrigger F;
	local Pawn P;

	foreach AllActors( class'FadeViewTrigger', F )
		if ( F.player!=None )
		{
			for ( P=Level.PawnList; P!=None; P=P.nextPawn )
				if ( PlayerPawn(P)!=None && P!=F.player && NetConnection(PlayerPawn(P).Player)!=None )
					PlayerPawn(P).ClientInstantFlash( F.player.InstantFlash, F.player.InstantFog * 1000 );
			return;
		}
}

// A thing players moved (carried, thrown, pushed), once it is still here: its exact
// place to every client. Position updates stop when it stops, and a rotation can
// stay behind (a thrown box landed askew on a client), so the last word is sent.
function SettleMoved()
{
	local DeusExDecoration D;
	local ThrownProjectile G;
	local int i;

	if ( Decos==0 )
		foreach AllActors( class'DeusExDecoration', D )
			if ( !D.bStatic && Decos<ArrayCount(Deco) )
			{
				Deco[Decos] = D;
				DecoAt[Decos] = D.Location;
				DecoRot[Decos] = D.Rotation;
				Decos++;
			}
	for ( i=0; i<Decos; i++ )
	{
		D = Deco[i];
		if ( D==None )
			continue;
		if ( D.Location!=DecoAt[i] || D.Rotation!=DecoRot[i] )
		{
			DecoAt[i] = D.Location;
			DecoRot[i] = D.Rotation;
			DecoMoving[i] = 1;
		}
		else if ( DecoMoving[i]!=0 )
		{
			DecoMoving[i] = 0;
			Settle( D );
		}
	}
	// Grenades and mines: each machine bounces its own copy and lays it down at a
	// random angle (ThrownProjectile.HitWall): once still here, the host's.
	foreach AllActors( class'ThrownProjectile', G )
		if ( G.Physics==PHYS_None && !G.bDeleteMe && !WasSettled( G ) )
		{
			Settled[NextSettled] = G;
			NextSettled = (NextSettled + 1) % ArrayCount(Settled);
			Settle( G );
		}
}

function bool WasSettled( ThrownProjectile G )
{
	local int i;

	for ( i=0; i<ArrayCount(Settled); i++ )
		if ( Settled[i]==G )
			return true;
	return false;
}

function Settle( Actor A )
{
	local Pawn P;

	for ( P=Level.PawnList; P!=None; P=P.nextPawn )
		if ( CoopPlayerCore(P)!=None && NetConnection(PlayerPawn(P).Player)!=None )
			CoopPlayerCore(P).ClientSettle( A, A.Location, A.Rotation );
}

// A character's weapon, dropped (DropWeapon), comes with deathmatch's no ammo:
// what single-player gives (DroppedAmmo).
function DroppedWeapons()
{
	local ScriptedPawn SP;
	local int i;

	for ( i=0; i<HeldCount; i++ )
		if ( Held[i]!=None && Held[i].Owner==None && Held[i].PickupAmmoCount==0 && Held[i].default.PickupAmmoCount>0 )
			Held[i].PickupAmmoCount = DroppedAmmo( Held[i] );
	HeldCount = 0;
	foreach AllActors( class'ScriptedPawn', SP )
		if ( DeusExWeapon(SP.Weapon)!=None && HeldCount<ArrayCount(Held) )
			Held[HeldCount++] = DeusExWeapon(SP.Weapon);
}

// Single-player's DeusExWeapon.SetDroppedAmmoCount, copied: Vanilla's DeusEx has
// none (its DropWeapon doesn't empty the weapon).
// Its ammo-type checks never match a weapon: the bias is a plain factor.
function int DroppedAmmo( DeusExWeapon W )
{
	local Human Host;
	local float Amount;

	if ( W.IsA('WeaponNanoVirusGrenade') || W.IsA('WeaponGasGrenade') || W.IsA('WeaponEMPGrenade') || W.IsA('WeaponLAM') )
		return 1;
	if ( W.default.PickupAmmoCount<=8 )
		Amount = Rand(4) + 1;
	else
		Amount = 1 + Rand(W.default.PickupAmmoCount) / 2;
	Host = Human(GetPlayerPawn());
	if ( Host!=None && Host.bAmmoHalved )
		Amount /= 2;
	if ( Host!=None && Host.bAmmoLethalBias )
		Amount *= 1.5;
	else if ( Host!=None && Host.bAmmoNonLethalBias )
		Amount *= 0.5;
	return Amount;
}

simulated event Timer()
{
	local ScriptedPawn SP;
	local DeusExPlayer Me;
	local DeusExWeapon W;
	local Actor A;

	Me = DeusExPlayer(GetPlayerPawn());
	if ( Me==None )
		return;
	class'CoopLaunch'.static.Joined(); // in a co-op game: no more rejoin tries
	class'CoopLaunch'.static.Remember( Level.GetAddressURL() );
	// Characters the host sends: their single-player code looks up the player.
	foreach AllActors( class'ScriptedPawn', SP )
		if ( SP.localPlayer==None )
			SP.localPlayer = Me;
	// What this machine shows and predicts (weapon info, skill costs, aug slots)
	// with single-player values, as the host uses them. (The flamethrower's burn
	// values time a burning player, with or without one on the map; players swim at
	// single-player speed: CoopWorld.) Measured: on a client only the player's own
	// console gets and sets class defaults (this actor's answers nothing).
	if ( InStr( PatchedClasses, " WeaponFlamethrower " )<0 )
	{
		PatchedClasses = PatchedClasses $ " WeaponFlamethrower ";
		class'CoopRules'.static.PatchWeapon( Me, class'WeaponFlamethrower' );
		class'CoopRules'.static.CopyDefault( Me, "CoopPlayer", "mpWaterSpeed", "WaterSpeed" );
	}
	foreach AllActors( class'DeusExWeapon', W )
		if ( InStr( PatchedClasses, " " $ W.Class.Name $ " " )<0 )
		{
			PatchedClasses = PatchedClasses $ " " $ W.Class.Name $ " ";
			class'CoopRules'.static.PatchWeapon( Me, W.Class );
		}
	// (Their owner is the player's skill or aug manager.)
	foreach AllActors( class'Actor', A )
		if ( (A.IsA('Skill') || A.IsA('Augmentation')) && A.Owner!=None && (A.Owner==Me || A.Owner.Owner==Me) )
			class'CoopRules'.static.SinglePlayerValues( A );
}

defaultproperties
{
	bAlwaysRelevant=True
	RemoteRole=ROLE_SimulatedProxy
}
