//=============================================================================
// CoopTestDropAway.
//
// ?CoopTest=DropAway (playtest 2026-11-20: "when dropping an item and you run away, the item despawns"; "I looted
// a guy, he had a sniper, I had no inventory space, the sniper disappeared"):
// 1. The client drops a medkit, goes far off, comes back: is it on the host, and on the client's machine?
// 2. The client, its inventory full, searches a body that holds a rifle: where is the rifle then?
// Verdicts: "RevNetTest: CHECK <what> ok|BAD".
//=============================================================================
class CoopTestDropAway extends CoopTest;

var Inventory Dropped;
var vector DropAt, Home;
var DeusExCarcass Body;
var Inventory Rifle;
var vector BodyAt;
var int Fillers;
var string ClientNear;
var DeusExCarcass HBody;
var Inventory HKnife;
var vector HostHome, HDropAt;
var DeusExCarcass FBody;
var Inventory FBig, FSmall, FMed;
var int HostMeds;

function Run( int t )
{
	local MedKit K;

	if ( t==4 )
	{
		Home = Remote.Location;
		K = Spawn( class'MedKit',,, Remote.Location + vect(0,0,40) );
		Remote.FrobTarget = K;
		Remote.HandleItemPickup( K );
		Log( "RevNetTest: the client has a medkit:" @ (K.Owner==Remote), 'RevNet' );
	}
	else if ( t==6 )
	{
		Remote.DropItem( Remote.FindInventoryType( class'MedKit' ), true );
		// (One of a stack goes as a new thing: the one lying by the client.)
		foreach RadiusActors( class'Inventory', Dropped, 200, Remote.Location )
			if ( MedKit(Dropped)!=None && Dropped.Owner==None )
				break;
		DropAt = Dropped.Location;
		Log( "RevNetTest: the client dropped" @ Dropped @ "at" @ DropAt @ "owner" @ Dropped.Owner @ "state" @ Dropped.GetStateName(), 'RevNet' );
	}
	else if ( t==9 )
		Away( Remote, 6000 );
	else if ( t==20 )
		Back();
	else if ( t==24 )
		Remote.ClientTest( "near" );
	else if ( t==26 )
	{
		Verdict( "a dropped item still there on the host after going away", Dropped!=None && !Dropped.bDeleteMe && Dropped.Owner==None );
		Verdict( "a dropped item seen again by the client after going away", InStr( ClientNear, "MedKit" )>=0 );
		LootSetup();
	}
	else if ( t==30 )
		Loot();
	else if ( t==33 )
	{
		Log( "RevNetTest: after the search: rifle" @ Rifle @ "deleted" @ (Rifle==None || Rifle.bDeleteMe)
			@ "owner" @ Rifle.Owner @ "at" @ Rifle.Location @ "from the body" @ VSize(Rifle.Location - BodyAt)
			@ "hidden" @ Rifle.bHidden @ "state" @ Rifle.GetStateName() @ "body" @ Body @ "body deleted" @ (Body==None || Body.bDeleteMe), 'RevNet' );
		Verdict( "a rifle the looter had no room for lies by the body", Rifle!=None && !Rifle.bDeleteMe && Rifle.Owner==None
			&& !Rifle.bHidden && VSize(Rifle.Location - BodyAt) < 200 );
		Remote.ClientTest( "near" );
	}
	else if ( t==36 )
	{
		Verdict( "the client sees the rifle by the body", InStr( ClientNear, "WeaponRifle" )>=0 );
		HostSetup();
	}
	// 3. (The testers' answers, 2026-12-12: "for both of us ... the combat knife and baton"; "I was host ... it could
	// be the client killed the enemy".) The host takes a knife from a body the client made, drops it, both go far
	// off and come back.
	else if ( t==40 )
		HostLoot();
	else if ( t==43 )
		HostDrop();
	else if ( t==46 )
	{
		Away( Host, 6000 );
		Away( Remote, 6000 );
	}
	else if ( t==54 || t==60 )
		KnifeLine( "while both are away" );
	else if ( t==62 )
	{
		Host.SetLocation( HostHome );
		Remote.SetLocation( HostHome + vect(0,0,10) - vector(Host.Rotation) * 60 );
		Remote.ClientSetLocation( Remote.Location, Remote.Rotation );
		ClientNear = "";
	}
	else if ( t==66 )
		Remote.ClientTest( "near" );
	else if ( t==68 )
	{
		KnifeLine( "after both came back" );
		Verdict( "a knife from a body, dropped by the host, still there after both went away", HKnife!=None && !HKnife.bDeleteMe
			&& HKnife.Owner==None && !HKnife.bHidden && VSize(HKnife.Location - HDropAt) < 300 );
		Verdict( "the client sees the host's dropped knife after both went away", InStr( ClientNear, "WeaponCombatKnife" )>=0 );
		FullSetup();
	}
	// 4. ("I was host ... they did not drop for me next to the body ... basically every item. Also medkits ... it
	// could be the client killed the enemy".) The host, with no room at all, searches a body the client made: it
	// holds a sword (large), binoculars (small), a medkit (the host has one already: a stack).
	else if ( t==72 )
		FullLoot();
	else if ( t==75 )
	{
		Thing( "the sword", FBig );
		Thing( "the binoculars", FSmall );
		Thing( "the medkit", FMed );
		Verdict( "a large weapon the host had no room for lies by the body", Lies( FBig ) );
		Verdict( "a small item the host had no room for lies by the body", Lies( FSmall ) );
		Verdict( "a medkit the host has a stack of went to the stack", Count( Host, class'MedKit' )==HostMeds + 1 );
		Verdict( "and no second medkit fell out of the body", FMed==None || FMed.bDeleteMe );
		ClientNear = "";
		Remote.ClientTest( "near" );
	}
	else if ( t==78 )
	{
		Verdict( "the client sees the sword by the body", InStr( ClientNear, "WeaponNanoSword" )>=0 );
		Verdict( "the client sees the binoculars by the body", InStr( ClientNear, "Binoculars" )>=0 );
		Done();
	}
}

function Reply( CoopPlayer From, string Text )
{
	if ( Left( Text, 5 )=="near:" )
		ClientNear = Text;
}

function Verdict( string What, bool bOk )
{
	if ( bOk )
		Log( "RevNetTest: CHECK" @ What @ "ok", 'RevNet' );
	else
		Log( "RevNetTest: CHECK" @ What @ "BAD", 'RevNet' );
}

// A player far off, where the host's things are no longer sent to it, then back.
function Away( DeusExPlayer Who, float Far )
{
	local vector Try;
	local int i;

	for ( i=0; i<16; i++ )
	{
		Try = Home + vector( rot(0,4096,0) * i ) * Far;
		if ( Who.SetLocation( Try ) )
		{
			Who.ClientSetLocation( Who.Location, Who.Rotation );
			Log( "RevNetTest:" @ Who @ "went" @ int(VSize(Who.Location - Home)) @ "away", 'RevNet' );
			return;
		}
	}
	Log( "RevNetTest: no place far off for" @ Who, 'RevNet' );
}

function KnifeLine( string When )
{
	if ( HKnife==None )
		Log( "RevNetTest: the knife" @ When $ ": gone (None)", 'RevNet' );
	else
		Log( "RevNetTest: the knife" @ When $ ":" @ HKnife @ "deleted" @ HKnife.bDeleteMe @ "owner" @ HKnife.Owner @ "at" @ HKnife.Location
			@ "hidden" @ HKnife.bHidden @ "state" @ HKnife.GetStateName() @ "life" @ HKnife.LifeSpan @ "role" @ HKnife.RemoteRole
			@ "physics" @ HKnife.Physics, 'RevNet' );
}

// A soldier with a knife, in front of the host, killed by the client.
function HostSetup()
{
	local ScriptedPawn P, Best;
	local Inventory Old;

	HostHome = Host.Location;
	foreach AllActors( class'ScriptedPawn', P )
		if ( P.Health>0 && !P.bInvincible && P.IsA('HumanMilitary') && (Best==None || VSize(P.Location - Host.Location) < VSize(Best.Location - Host.Location)) )
			Best = P;
	if ( Best==None )
	{
		Log( "RevNetTest: no soldier left for the host", 'RevNet' );
		return;
	}
	Old = Host.FindInventoryType( class'WeaponCombatKnife' ); // (one the host has already: a body's is then only destroyed)
	if ( Old!=None )
	{
		Host.DeleteInventory( Old );
		Old.Destroy();
	}
	Best.SetLocation( Host.Location + vector(Host.Rotation) * 80 );
	HKnife = Best.FindInventoryType( class'WeaponCombatKnife' );
	if ( HKnife==None )
	{
		HKnife = Spawn( class'WeaponCombatKnife',,, Best.Location );
		HKnife.GiveTo( Best );
	}
	Best.TakeDamage( 1000, Remote, Best.Location, vect(0,0,0), 'Shot' );
	Log( "RevNetTest: a soldier with a knife by the host, killed by the client:" @ Best @ "knife" @ HKnife, 'RevNet' );
}

function HostLoot()
{
	local DeusExCarcass C;

	foreach RadiusActors( class'DeusExCarcass', C, 300, Host.Location )
		if ( C!=Body )
			HBody = C;
	if ( HBody==None )
	{
		Log( "RevNetTest: no body for the host to search", 'RevNet' );
		return;
	}
	KnifeLine( "before the host's search" );
	Host.FrobTarget = HBody;
	Host.DoFrob( Host, None );
	KnifeLine( "after the host's search" );
}

function HostDrop()
{
	if ( HKnife==None || HKnife.Owner!=Host )
	{
		Log( "RevNetTest: the host has no knife to drop", 'RevNet' );
		return;
	}
	Log( "RevNetTest: the host drops the knife:" @ Host.DropItem( HKnife, true ), 'RevNet' );
	HDropAt = HKnife.Location;
	KnifeLine( "just dropped" );
}

function Back()
{
	Remote.SetLocation( Home );
	Remote.ClientSetLocation( Remote.Location, Remote.Rotation );
	Log( "RevNetTest: the client is back," @ int(VSize(Remote.Location - DropAt)) @ "from the medkit", 'RevNet' );
}

// A body holding a rifle by the client, and the client's inventory full.
function LootSetup()
{
	local ScriptedPawn P, Best;
	local Inventory I;

	foreach AllActors( class'ScriptedPawn', P )
		if ( P.Health>0 && !P.bInvincible && P.IsA('HumanMilitary') && (Best==None || VSize(P.Location - Remote.Location) < VSize(Best.Location - Remote.Location)) )
			Best = P;
	if ( Best==None )
		return;
	Best.SetLocation( Remote.Location + vector(Remote.Rotation) * 80 );
	Rifle = Spawn( class'WeaponRifle',,, Best.Location );
	Rifle.GiveTo( Best );
	Best.TakeDamage( 1000, None, Best.Location, vect(0,0,0), 'Shot' );
	// Full: one of each of many kinds (a player carries one of a weapon), until a rifle no longer fits.
	Fill( Remote, class'WeaponRifle', "WeaponGEPGun,WeaponFlamethrower,WeaponPlasmaRifle,WeaponAssaultGun,WeaponAssaultShotgun,WeaponLAW,"
		$ "WeaponSawedOffShotgun,WeaponMiniCrossbow,WeaponStealthPistol,WeaponCrowbar,WeaponSword,WeaponBaton,"
		$ "WeaponCombatKnife,WeaponPepperGun,BallisticArmor,HazMatSuit,Rebreather,TechGoggles,AdaptiveArmor,"
		$ "Lockpick,Multitool,BioelectricCell,Flare,SoyFood,Candybar,Liquor40oz,WineBottle,Cigarettes,FireExtinguisher" );
	Log( "RevNetTest: a body with a rifle:" @ Best @ "rifle" @ Rifle, 'RevNet' );
}

// Who's inventory filled with one of each kind until a Probe no longer fits.
function Fill( DeusExPlayer Who, class<Inventory> ProbeClass, string Kinds )
{
	local string K;
	local Inventory I, Probe;
	local int c;

	Probe = Spawn( ProbeClass,,, Who.Location + vect(0,0,300) );
	while ( Kinds!="" && Who.FindInventorySlot( Probe, true ) )
	{
		c = InStr( Kinds, "," );
		if ( c<0 )
		{
			K = Kinds;
			Kinds = "";
		}
		else
		{
			K = Left( Kinds, c );
			Kinds = Mid( Kinds, c + 1 );
		}
		I = Spawn( class<Inventory>( DynamicLoadObject( "DeusEx." $ K, class'Class' ) ),,, Who.Location + vect(0,0,300) );
		if ( I==None )
			continue;
		Who.FrobTarget = I;
		if ( !Who.HandleItemPickup( I ) && !I.bDeleteMe && I.Owner==None )
			I.Destroy();
		else if ( I.Owner==None && !I.bDeleteMe )
			I.SpawnCopy( Who ); // (HandleItemPickup only says yes: the frob gives it)
		Fillers++;
	}
	Log( "RevNetTest:" @ Who @ "filled with" @ Fillers @ "things; a" @ ProbeClass.Name @ "fits:" @ Who.FindInventorySlot( Probe, true ), 'RevNet' );
	Probe.Destroy();
}

function int Count( DeusExPlayer Who, class<DeusExPickup> C )
{
	local DeusExPickup P;

	P = DeusExPickup(Who.FindInventoryType( C ));
	if ( P==None )
		return 0;
	return P.NumCopies;
}

function bool Lies( Inventory I )
{
	return I!=None && !I.bDeleteMe && I.Owner==None && !I.bHidden && VSize(I.Location - FBody.Location) < 200;
}

function Thing( string What, Inventory I )
{
	if ( I==None )
		Log( "RevNetTest:" @ What $ ": gone (None)", 'RevNet' );
	else
		Log( "RevNetTest:" @ What $ ":" @ I @ "deleted" @ I.bDeleteMe @ "owner" @ I.Owner @ "at" @ I.Location @ "from the body"
			@ int(VSize(I.Location - FBody.Location)) @ "hidden" @ I.bHidden @ "state" @ I.GetStateName() @ "life" @ I.LifeSpan, 'RevNet' );
}

// A soldier by the host with a sword, binoculars and a medkit, killed by the client; the host's inventory full to
// the last square.
function FullSetup()
{
	local ScriptedPawn P, Best;
	local Inventory Old;

	foreach AllActors( class'ScriptedPawn', P )
		if ( P.Health>0 && !P.bInvincible && P.IsA('HumanMilitary') && (Best==None || VSize(P.Location - Host.Location) < VSize(Best.Location - Host.Location)) )
			Best = P;
	if ( Best==None )
	{
		Log( "RevNetTest: no soldier left for part 4", 'RevNet' );
		return;
	}
	Fillers = 0;
	Fill( Host, class'WeaponRifle', "WeaponGEPGun,WeaponFlamethrower,WeaponPlasmaRifle,WeaponAssaultGun,WeaponAssaultShotgun,WeaponLAW,"
		$ "WeaponSawedOffShotgun,WeaponMiniCrossbow,WeaponStealthPistol,WeaponCrowbar,WeaponSword,WeaponBaton,"
		$ "WeaponCombatKnife,WeaponPepperGun,BallisticArmor,HazMatSuit,Rebreather,TechGoggles,AdaptiveArmor" );
	Fill( Host, class'Binoculars', "MedKit,Lockpick,Multitool,BioelectricCell,Flare,SoyFood,Candybar,Sodacan,Liquor40oz,WineBottle,"
		$ "LiquorBottle,Cigarettes,FireExtinguisher,WeaponProd,WeaponPistol,WeaponShuriken,WeaponLAM,WeaponGasGrenade,"
		$ "WeaponEMPGrenade,WeaponNanoVirusGrenade,WeaponHideAGun,VialAmbrosia,AugmentationUpgradeCannister,Credits" );
	Old = Host.FindInventoryType( class'WeaponNanoSword' );
	if ( Old!=None )
		Log( "RevNetTest: the host has a sword already", 'RevNet' );
	HostMeds = Count( Host, class'MedKit' );
	Best.SetLocation( Host.Location + vector(Host.Rotation) * 80 );
	FBig = Spawn( class'WeaponNanoSword',,, Best.Location );
	FBig.GiveTo( Best );
	FSmall = Spawn( class'Binoculars',,, Best.Location );
	FSmall.GiveTo( Best );
	FMed = Spawn( class'MedKit',,, Best.Location );
	FMed.GiveTo( Best );
	Best.TakeDamage( 1000, Remote, Best.Location, vect(0,0,0), 'Shot' );
	Log( "RevNetTest: part 4: a soldier with a sword, binoculars and a medkit, killed by the client:" @ Best @ "; the host has"
		@ HostMeds @ "medkits; a sword fits:" @ Host.FindInventorySlot( FBig, true ) @ "binoculars fit:" @ Host.FindInventorySlot( FSmall, true ), 'RevNet' );
}

function FullLoot()
{
	local DeusExCarcass C;

	foreach RadiusActors( class'DeusExCarcass', C, 300, Host.Location )
		if ( C!=Body && C!=HBody )
			FBody = C;
	if ( FBody==None )
	{
		Log( "RevNetTest: no body for part 4", 'RevNet' );
		return;
	}
	Thing( "before the search, the sword", FBig );
	Thing( "before the search, the binoculars", FSmall );
	Thing( "before the search, the medkit", FMed );
	Host.FrobTarget = FBody;
	Host.DoFrob( Host, None );
	Log( "RevNetTest: the host searched" @ FBody @ "(deleted" @ FBody.bDeleteMe $ ")", 'RevNet' );
}

function Loot()
{
	foreach RadiusActors( class'DeusExCarcass', Body, 300, Remote.Location )
		break;
	if ( Body==None )
	{
		Log( "RevNetTest: no body to search", 'RevNet' );
		return;
	}
	BodyAt = Body.Location;
	if ( Rifle!=None && Rifle.Owner!=Body )
		Log( "RevNetTest: the rifle's owner before the search:" @ Rifle.Owner, 'RevNet' );
	Remote.FrobTarget = Body;
	Remote.DoFrob( Remote, None );
	Log( "RevNetTest: the client searched" @ Body, 'RevNet' );
}
