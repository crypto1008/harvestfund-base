// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title HarvestFund V2
/// @notice Advance funding for farmers — produce delivery, reviews,
///         cooperative farming, insurance pool, recurring supporters,
///         early repayment bonus and weather risk levels
/// @dev Base Mainnet — EVM compatible

contract HarvestFund {

    // ── Platform ──────────────────────────────────
    address public platformOwner;
    address public treasury;
    uint256 public platformFeePercent    = 150;  // 1.5%
    uint256 public insurancePoolPercent  = 200;  // 2%
    uint256 public minimumFunding        = 0.001 ether;
    uint256 public earlyRepayBonus       = 10;
    uint256 public totalCampaigns;
    uint256 public totalFunders;
    uint256 public totalVolume;
    uint256 public insurancePool;

    // ── Enums ─────────────────────────────────────
    enum ReturnType { Produce, CashLow, CashHigh }
    enum CropType   { Vegetables, Fruits, Grains, Spices, Other }
    enum RiskLevel  { Low, Medium, High }
    enum Status     { Active, Funded, Growing, Harvested, Completed, Cancelled, Defaulted }

    // ── Structs ───────────────────────────────────
    struct Campaign {
        uint256   id;
        address   farmer;
        string    farmName;
        string    description;
        string    location;
        string    state;
        CropType  cropType;
        RiskLevel riskLevel;
        uint256   goalAmount;
        uint256   fundedAmount;
        uint256   fundingDeadline;
        uint256   harvestDate;
        uint256   repaymentDeadline;
        uint256   cashLowReturn;
        uint256   cashHighReturn;
        string    produceDescription;
        string    tags;
        Status    status;
        uint256   createdAt;
        uint256   totalRepaid;
        bool      earlyRepaid;
        bool      isCoop;
        uint256   season;
    }

    struct Funder {
        address    wallet;
        uint256    amount;
        ReturnType returnType;
        bool       settled;
        uint256    timestamp;
        string     deliveryAddress;
        bool       produceShipped;
        bool       produceConfirmed;
        string     trackingInfo;
    }

    struct FarmerProfile {
        uint256 totalRaised;
        uint256 totalRepaid;
        uint256 completedHarvests;
        uint256 activeCampaigns;
        uint256 reputationScore;
        bool    isVerified;
        bool    isBlacklisted;
        uint256 totalReviews;
        uint256 totalRatingPoints;
        uint256 earlyRepayments;
        uint256 currentSeason;
    }

    struct HarvestUpdate {
        string  message;
        string  photoDescription;
        uint256 timestamp;
        Status  stage;
    }

    struct Review {
        address reviewer;
        uint8   rating;
        string  comment;
        bool    wouldFundAgain;
        uint256 timestamp;
    }

    struct CoopMember {
        address farmer;
        uint256 sharePercent;
        uint256 landAcres;
    }

    struct RecurringSupporter {
        bool    active;
        uint256 preferredReturnType;
        uint256 joinedAt;
        uint256 totalContributed;
        uint256 campaignsSupported;
    }

    struct InsuranceClaim {
        string  reason;
        uint256 claimAmount;
        bool    approved;
        uint256 timestamp;
    }

    // ── Storage ───────────────────────────────────
    mapping(uint256 => Campaign)                               public campaigns;
    mapping(uint256 => mapping(address => Funder))             public funders;
    mapping(uint256 => address[])                              public campaignFunders;
    mapping(uint256 => HarvestUpdate[])                        public harvestUpdates;
    mapping(uint256 => Review[])                               public campaignReviews;
    mapping(uint256 => mapping(address => bool))               public hasReviewed;
    mapping(uint256 => CoopMember[])                           public coopMembers;
    mapping(address => FarmerProfile)                          public farmerProfiles;
    mapping(address => uint256[])                              public farmerCampaigns;
    mapping(address => uint256[])                              public funderPortfolio;
    mapping(address => bool)                                   public isFunder;
    mapping(address => mapping(address => RecurringSupporter)) public recurringSupport;
    mapping(address => address[])                              public farmerSupporters;
    mapping(uint256 => InsuranceClaim[])                       public insuranceClaims;
    mapping(string  => uint256[])                              public campaignsByState;
    mapping(uint256 => mapping(address => uint256))            public deliveryIndex;
    mapping(uint256 => address[])                              public deliveryFunders;
    mapping(uint256 => mapping(address => string))             public deliveryAddresses;
    mapping(uint256 => mapping(address => string))             public trackingInfoMap;
    mapping(uint256 => mapping(address => uint256))            public estimatedDelivery;

    // ── Events ────────────────────────────────────
    event CampaignCreated(uint256 indexed id, address indexed farmer, string farmName, uint256 goal, CropType crop, RiskLevel risk);
    event CampaignFunded(uint256 indexed id, address indexed funder, uint256 amount, ReturnType rt);
    event GoalReached(uint256 indexed id, uint256 total);
    event UpdatePosted(uint256 indexed id, string message, Status stage);
    event ProduceShipped(uint256 indexed id, address indexed funder, string tracking);
    event ProduceConfirmed(uint256 indexed id, address indexed funder);
    event FunderSettled(uint256 indexed id, address indexed funder, uint256 amount);
    event ReviewPosted(uint256 indexed id, address indexed reviewer, uint8 rating);
    event CampaignCompleted(uint256 indexed id);
    event CampaignCancelled(uint256 indexed id);
    event CampaignDefaulted(uint256 indexed id, address indexed farmer);
    event RefundIssued(uint256 indexed id, address indexed funder, uint256 amount);
    event EarlyRepayBonus(uint256 indexed id, address indexed farmer, uint256 pts);
    event RecurringRegistered(address indexed funder, address indexed farmer);
    event InsuranceClaimFiled(uint256 indexed id, uint256 amount);
    event InsurancePaid(uint256 indexed id, uint256 amount);
    event CoopCreated(uint256 indexed id, uint256 members);

    // ── Modifiers ─────────────────────────────────
    modifier onlyOwner() {
        require(msg.sender == platformOwner, "Not platform owner");
        _;
    }
    modifier onlyFarmer(uint256 _id) {
        require(msg.sender == campaigns[_id].farmer, "Not campaign farmer");
        _;
    }
    modifier exists(uint256 _id) {
        require(_id < totalCampaigns, "Campaign does not exist");
        _;
    }
    modifier notBlacklisted() {
        require(!farmerProfiles[msg.sender].isBlacklisted, "Farmer is blacklisted");
        _;
    }

    constructor(address _treasury) {
        platformOwner = msg.sender;
        treasury      = _treasury;
    }

    // ══════════════════════════════════════════════
    // INTERNAL HELPERS
    // ══════════════════════════════════════════════

    function _refundAll(uint256 _id) internal {
        address[] storage fl = campaignFunders[_id];
        for (uint256 i = 0; i < fl.length; i++) {
            uint256 amt = funders[_id][fl[i]].amount;
            if (amt > 0) {
                funders[_id][fl[i]].amount = 0;
                payable(fl[i]).transfer(amt);
                emit RefundIssued(_id, fl[i], amt);
            }
        }
    }

    function _calcReturn(
        uint256 _amt, ReturnType _rt, uint256 _low, uint256 _high
    ) internal pure returns (uint256) {
        if (_rt == ReturnType.Produce)  return 0;
        if (_rt == ReturnType.CashLow)  return _amt + (_amt * _low)  / 100;
        return _amt + (_amt * _high) / 100;
    }

    function _cashFunded(uint256 _id) internal view returns (uint256 total) {
        address[] storage fl = campaignFunders[_id];
        for (uint256 i = 0; i < fl.length; i++) {
            if (funders[_id][fl[i]].returnType != ReturnType.Produce)
                total += funders[_id][fl[i]].amount;
        }
    }

    function _cashSettled(uint256 _id) internal view returns (bool) {
        address[] storage fl = campaignFunders[_id];
        for (uint256 i = 0; i < fl.length; i++) {
            Funder storage f = funders[_id][fl[i]];
            if (f.returnType != ReturnType.Produce && !f.settled) return false;
        }
        return true;
    }

    function _allSettled(uint256 _id) internal view returns (bool) {
        address[] storage fl = campaignFunders[_id];
        for (uint256 i = 0; i < fl.length; i++) {
            if (!funders[_id][fl[i]].settled) return false;
        }
        return true;
    }

    function _release(uint256 _id) internal {
        Campaign storage c = campaigns[_id];
        c.status = Status.Funded;

        uint256 insFee  = (c.fundedAmount * insurancePoolPercent) / 10000;
        uint256 platFee = (c.fundedAmount * platformFeePercent)   / 10000;
        uint256 payout  = c.fundedAmount - insFee - platFee;

        insurancePool += insFee;
        payable(treasury).transfer(platFee);

        if (c.isCoop) {
            CoopMember[] storage mems = coopMembers[_id];
            for (uint256 i = 0; i < mems.length; i++) {
                uint256 mp = (payout * mems[i].sharePercent) / 100;
                payable(mems[i].farmer).transfer(mp);
                farmerProfiles[mems[i].farmer].totalRaised += mp;
            }
        } else {
            payable(c.farmer).transfer(payout);
            farmerProfiles[c.farmer].totalRaised    += c.fundedAmount;
            farmerProfiles[c.farmer].activeCampaigns--;
        }

        emit GoalReached(_id, c.fundedAmount);
    }

    function _validate(
        string calldata name, string calldata desc,
        string calldata loc,  string calldata state,
        uint256 goal, uint256 ddays, uint256 hdays,
        uint256 lowR, uint256 highR
    ) internal pure {
        require(bytes(name).length > 0,  "Farm name required");
        require(bytes(desc).length > 0,  "Description required");
        require(bytes(loc).length > 0,   "Location required");
        require(bytes(state).length > 0, "State required");
        require(goal > 0,                "Goal must be > 0");
        require(ddays >= 7,              "Min 7 days funding");
        require(ddays <= 60,             "Max 60 days funding");
        require(hdays >= 30,             "Min 30 days to harvest");
        require(hdays <= 365,            "Max 365 days to harvest");
        require(lowR >= 3,               "Min 3 percent low return");
        require(lowR <= 20,              "Max 20 percent low return");
        require(highR > lowR,            "High return must exceed low");
        require(highR <= 50,             "Max 50 percent high return");
    }

    // ══════════════════════════════════════════════
    // FEATURE 1 — CREATE CAMPAIGN
    // ══════════════════════════════════════════════

    function createCampaign(
        string    calldata _name,
        string    calldata _desc,
        string    calldata _loc,
        string    calldata _state,
        CropType           _crop,
        RiskLevel          _risk,
        uint256            _goal,
        uint256            _ddays,
        uint256            _hdays,
        uint256            _lowR,
        uint256            _highR,
        string    calldata _prodDesc,
        string    calldata _tags
    ) external notBlacklisted {
        _validate(_name, _desc, _loc, _state, _goal, _ddays, _hdays, _lowR, _highR);

        uint256 fd = block.timestamp + (_ddays * 1 days);
        uint256 hd = block.timestamp + (_hdays * 1 days);
        uint256 s  = farmerProfiles[msg.sender].currentSeason + 1;

        campaigns[totalCampaigns] = Campaign({
            id: totalCampaigns, farmer: msg.sender,
            farmName: _name, description: _desc,
            location: _loc, state: _state,
            cropType: _crop, riskLevel: _risk,
            goalAmount: _goal, fundedAmount: 0,
            fundingDeadline: fd, harvestDate: hd,
            repaymentDeadline: hd + 30 days,
            cashLowReturn: _lowR, cashHighReturn: _highR,
            produceDescription: _prodDesc, tags: _tags,
            status: Status.Active, createdAt: block.timestamp,
            totalRepaid: 0, earlyRepaid: false,
            isCoop: false, season: s
        });

        farmerProfiles[msg.sender].activeCampaigns++;
        farmerProfiles[msg.sender].currentSeason = s;
        farmerCampaigns[msg.sender].push(totalCampaigns);
        campaignsByState[_state].push(totalCampaigns);

        // notify recurring supporters
        address[] storage sups = farmerSupporters[msg.sender];
        for (uint256 i = 0; i < sups.length; i++) {
            if (recurringSupport[msg.sender][sups[i]].active)
                funderPortfolio[sups[i]].push(totalCampaigns);
        }

        emit CampaignCreated(totalCampaigns, msg.sender, _name, _goal, _crop, _risk);
        totalCampaigns++;
    }

    // ══════════════════════════════════════════════
    // FEATURE 2 — COOPERATIVE FARMING
    // ══════════════════════════════════════════════

    function createCoopCampaign(
        string    calldata _name,
        string    calldata _desc,
        string    calldata _loc,
        string    calldata _state,
        CropType           _crop,
        RiskLevel          _risk,
        uint256            _goal,
        uint256            _ddays,
        uint256            _hdays,
        uint256            _lowR,
        uint256            _highR,
        string    calldata _prodDesc,
        string    calldata _tags,
        address[] calldata _farmers,
        uint256[] calldata _shares,
        uint256[] calldata _acres
    ) external notBlacklisted {
        require(_farmers.length == _shares.length, "Arrays mismatch");
        require(_farmers.length >= 2,  "Min 2 members");
        require(_farmers.length <= 10, "Max 10 members");

        uint256 tot = 0;
        for (uint256 i = 0; i < _shares.length; i++) tot += _shares[i];
        require(tot == 100, "Shares must total 100");

        _validate(_name, _desc, _loc, _state, _goal, _ddays, _hdays, _lowR, _highR);

        uint256 fd = block.timestamp + (_ddays * 1 days);
        uint256 hd = block.timestamp + (_hdays * 1 days);

        campaigns[totalCampaigns] = Campaign({
            id: totalCampaigns, farmer: msg.sender,
            farmName: _name, description: _desc,
            location: _loc, state: _state,
            cropType: _crop, riskLevel: _risk,
            goalAmount: _goal, fundedAmount: 0,
            fundingDeadline: fd, harvestDate: hd,
            repaymentDeadline: hd + 30 days,
            cashLowReturn: _lowR, cashHighReturn: _highR,
            produceDescription: _prodDesc, tags: _tags,
            status: Status.Active, createdAt: block.timestamp,
            totalRepaid: 0, earlyRepaid: false,
            isCoop: true,
            season: farmerProfiles[msg.sender].currentSeason + 1
        });

        for (uint256 i = 0; i < _farmers.length; i++) {
            coopMembers[totalCampaigns].push(CoopMember({
                farmer: _farmers[i], sharePercent: _shares[i], landAcres: _acres[i]
            }));
            farmerCampaigns[_farmers[i]].push(totalCampaigns);
        }

        farmerProfiles[msg.sender].activeCampaigns++;
        campaignsByState[_state].push(totalCampaigns);

        emit CoopCreated(totalCampaigns, _farmers.length);
        totalCampaigns++;
    }

    // ══════════════════════════════════════════════
    // FEATURE 3 — FUND WITH DELIVERY ADDRESS
    // ══════════════════════════════════════════════

    function fund(
        uint256          _id,
        ReturnType       _rt,
        string  calldata _delivery
    ) external payable exists(_id) {
        Campaign storage c = campaigns[_id];
        require(c.status == Status.Active,                  "Not active");
        require(block.timestamp <= c.fundingDeadline,       "Deadline passed");
        require(msg.value >= minimumFunding,                "Below minimum");
        require(msg.sender != c.farmer,                     "Farmer cannot fund own");
        require(c.fundedAmount + msg.value <= c.goalAmount, "Exceeds goal");

        if (_rt == ReturnType.Produce)
            require(bytes(_delivery).length > 0, "Delivery address required");

        if (funders[_id][msg.sender].amount == 0) {
            campaignFunders[_id].push(msg.sender);
            if (!isFunder[msg.sender]) { isFunder[msg.sender] = true; totalFunders++; }
            funderPortfolio[msg.sender].push(_id);
        }

        funders[_id][msg.sender].wallet          = msg.sender;
        funders[_id][msg.sender].amount         += msg.value;
        funders[_id][msg.sender].returnType      = _rt;
        funders[_id][msg.sender].timestamp       = block.timestamp;
        funders[_id][msg.sender].deliveryAddress = _delivery;

        if (_rt == ReturnType.Produce) {
            deliveryAddresses[_id][msg.sender] = _delivery;
            deliveryFunders[_id].push(msg.sender);
            estimatedDelivery[_id][msg.sender] = c.harvestDate + 7 days;
        }

        c.fundedAmount += msg.value;
        totalVolume    += msg.value;

        RecurringSupporter storage rs = recurringSupport[c.farmer][msg.sender];
        if (rs.active) { rs.totalContributed += msg.value; rs.campaignsSupported++; }

        if (c.fundedAmount >= c.goalAmount) _release(_id);

        emit CampaignFunded(_id, msg.sender, msg.value, _rt);
    }

    // ── Produce Shipping ──────────────────────────

    function shipProduce(
        uint256          _id,
        address          _funder,
        string  calldata _tracking,
        uint256          _days
    ) external exists(_id) onlyFarmer(_id) {
        require(
            campaigns[_id].status == Status.Harvested ||
            campaigns[_id].status == Status.Funded,    "Not ready"
        );
        Funder storage f = funders[_id][_funder];
        require(f.returnType == ReturnType.Produce, "Not produce funder");
        require(!f.produceShipped, "Already shipped");

        f.produceShipped           = true;
        f.trackingInfo             = _tracking;
        trackingInfoMap[_id][_funder] = _tracking;
        estimatedDelivery[_id][_funder] = block.timestamp + (_days * 1 days);

        farmerProfiles[campaigns[_id].farmer].reputationScore += 5;
        emit ProduceShipped(_id, _funder, _tracking);
    }

    function confirmProduce(uint256 _id) external exists(_id) {
        Funder storage f = funders[_id][msg.sender];
        require(f.returnType == ReturnType.Produce, "Not produce funder");
        require(f.produceShipped,   "Not shipped");
        require(!f.produceConfirmed,"Already confirmed");

        f.produceConfirmed = true;
        f.settled          = true;

        farmerProfiles[campaigns[_id].farmer].reputationScore += 10;
        emit ProduceConfirmed(_id, msg.sender);

        if (_allSettled(_id)) {
            campaigns[_id].status = Status.Completed;
            farmerProfiles[campaigns[_id].farmer].completedHarvests++;
            farmerProfiles[campaigns[_id].farmer].reputationScore += 100;
            emit CampaignCompleted(_id);
        }
    }

    // ══════════════════════════════════════════════
    // FEATURE 4 — HARVEST UPDATES
    // ══════════════════════════════════════════════

    function postUpdate(
        uint256          _id,
        string  calldata _msg,
        string  calldata _photo,
        Status           _stage
    ) external exists(_id) onlyFarmer(_id) {
        Campaign storage c = campaigns[_id];
        require(
            c.status == Status.Funded   ||
            c.status == Status.Growing  ||
            c.status == Status.Harvested, "Wrong stage"
        );
        require(bytes(_msg).length > 0, "Message empty");
        require(_stage == Status.Growing || _stage == Status.Harvested, "Invalid stage");

        c.status = _stage;
        harvestUpdates[_id].push(HarvestUpdate({
            message: _msg, photoDescription: _photo,
            timestamp: block.timestamp, stage: _stage
        }));

        farmerProfiles[c.farmer].reputationScore += 5;
        emit UpdatePosted(_id, _msg, _stage);
    }

    // ══════════════════════════════════════════════
    // FEATURE 5 — REPAYMENT WITH EARLY BONUS
    // ══════════════════════════════════════════════

    function repayFunders(uint256 _id) external payable exists(_id) onlyFarmer(_id) {
        Campaign storage c = campaigns[_id];
        require(
            c.status == Status.Harvested ||
            c.status == Status.Funded    ||
            c.status == Status.Growing,   "Not ready"
        );
        require(msg.value > 0, "Must send ETH");

        uint256 insFee  = (msg.value * insurancePoolPercent) / 10000;
        uint256 platFee = (msg.value * platformFeePercent)   / 10000;
        uint256 dist    = msg.value - insFee - platFee;

        insurancePool += insFee;
        payable(treasury).transfer(platFee);

        if (block.timestamp < c.harvestDate && !c.earlyRepaid) {
            c.earlyRepaid = true;
            farmerProfiles[c.farmer].reputationScore += earlyRepayBonus;
            farmerProfiles[c.farmer].earlyRepayments++;
            emit EarlyRepayBonus(_id, c.farmer, earlyRepayBonus);
        }

        uint256 cf = _cashFunded(_id);
        if (cf > 0) {
            address[] storage fl = campaignFunders[_id];
            for (uint256 i = 0; i < fl.length; i++) {
                Funder storage f = funders[_id][fl[i]];
                if (!f.settled && f.returnType != ReturnType.Produce) {
                    uint256 share  = (f.amount * 10000) / cf;
                    uint256 payout = (dist * share) / 10000;
                    f.settled = true;
                    payable(fl[i]).transfer(payout);
                    emit FunderSettled(_id, fl[i], payout);
                }
            }
        }

        c.totalRepaid += msg.value;
        farmerProfiles[c.farmer].totalRepaid     += msg.value;
        farmerProfiles[c.farmer].reputationScore += 20;

        if (_cashSettled(_id)) {
            c.status = Status.Completed;
            farmerProfiles[c.farmer].completedHarvests++;
            farmerProfiles[c.farmer].reputationScore += 100;
            emit CampaignCompleted(_id);
        }
    }

    // ══════════════════════════════════════════════
    // FEATURE 6 — FUNDER REVIEWS
    // ══════════════════════════════════════════════

    function leaveReview(
        uint256          _id,
        uint8            _rating,
        string  calldata _comment,
        bool             _again
    ) external exists(_id) {
        require(funders[_id][msg.sender].amount > 0, "Not a funder");
        require(!hasReviewed[_id][msg.sender],        "Already reviewed");
        require(_rating >= 1 && _rating <= 5,         "Rating 1-5 only");
        require(
            campaigns[_id].status == Status.Completed ||
            campaigns[_id].status == Status.Harvested, "Not ready"
        );

        campaignReviews[_id].push(Review({
            reviewer: msg.sender, rating: _rating,
            comment: _comment, wouldFundAgain: _again,
            timestamp: block.timestamp
        }));

        hasReviewed[_id][msg.sender] = true;

        FarmerProfile storage fp = farmerProfiles[campaigns[_id].farmer];
        fp.totalReviews++;
        fp.totalRatingPoints       += _rating;
        fp.reputationScore         += uint256(_rating) * 5;

        emit ReviewPosted(_id, msg.sender, _rating);
    }

    // ══════════════════════════════════════════════
    // FEATURE 7 — RECURRING SUPPORTER
    // ══════════════════════════════════════════════

    function registerSupport(address _farmer, uint256 _prefRT) external {
        require(_farmer != address(0) && _farmer != msg.sender, "Invalid farmer");
        require(_prefRT <= 2, "Invalid return type");

        if (!recurringSupport[_farmer][msg.sender].active)
            farmerSupporters[_farmer].push(msg.sender);

        recurringSupport[_farmer][msg.sender] = RecurringSupporter({
            active: true, preferredReturnType: _prefRT,
            joinedAt: block.timestamp,
            totalContributed:   recurringSupport[_farmer][msg.sender].totalContributed,
            campaignsSupported: recurringSupport[_farmer][msg.sender].campaignsSupported
        });

        emit RecurringRegistered(msg.sender, _farmer);
    }

    function unregisterSupport(address _farmer) external {
        require(recurringSupport[_farmer][msg.sender].active, "Not a supporter");
        recurringSupport[_farmer][msg.sender].active = false;
    }

    // ══════════════════════════════════════════════
    // FEATURE 8 — CROP INSURANCE POOL
    // ══════════════════════════════════════════════

    function fileClaim(
        uint256          _id,
        string  calldata _reason,
        uint256          _amount
    ) external exists(_id) onlyFarmer(_id) {
        require(
            campaigns[_id].status == Status.Growing  ||
            campaigns[_id].status == Status.Funded   ||
            campaigns[_id].status == Status.Harvested, "Wrong stage"
        );
        require(_amount > 0 && _amount <= insurancePool, "Invalid claim amount");
        require(bytes(_reason).length > 0, "Reason required");

        insuranceClaims[_id].push(InsuranceClaim({
            reason: _reason, claimAmount: _amount,
            approved: false, timestamp: block.timestamp
        }));

        emit InsuranceClaimFiled(_id, _amount);
    }

    function approveClaim(uint256 _id, uint256 _idx) external onlyOwner exists(_id) {
        InsuranceClaim storage cl = insuranceClaims[_id][_idx];
        require(!cl.approved,                    "Already approved");
        require(cl.claimAmount <= insurancePool, "Pool insufficient");

        cl.approved    = true;
        insurancePool -= cl.claimAmount;

        uint256 cf = _cashFunded(_id);
        if (cf > 0) {
            address[] storage fl = campaignFunders[_id];
            for (uint256 i = 0; i < fl.length; i++) {
                Funder storage f = funders[_id][fl[i]];
                if (!f.settled && f.returnType != ReturnType.Produce) {
                    uint256 share  = (f.amount * 10000) / cf;
                    uint256 payout = (cl.claimAmount * share) / 10000;
                    if (payout > 0) payable(fl[i]).transfer(payout);
                }
            }
        }

        emit InsurancePaid(_id, cl.claimAmount);
    }

    // ══════════════════════════════════════════════
    // REFUND & DEFAULT
    // ══════════════════════════════════════════════

    function cancelCampaign(uint256 _id) external exists(_id) onlyFarmer(_id) {
        require(campaigns[_id].status == Status.Active, "Not active");
        campaigns[_id].status = Status.Cancelled;
        farmerProfiles[campaigns[_id].farmer].activeCampaigns--;
        _refundAll(_id);
        emit CampaignCancelled(_id);
    }

    function refundExpired(uint256 _id) external exists(_id) {
        Campaign storage c = campaigns[_id];
        require(c.status == Status.Active,           "Not active");
        require(block.timestamp > c.fundingDeadline, "Deadline not passed");
        require(c.fundedAmount < c.goalAmount,       "Goal reached");
        c.status = Status.Cancelled;
        _refundAll(_id);
        emit CampaignCancelled(_id);
    }

    function markDefaulted(uint256 _id) external exists(_id) {
        Campaign storage c = campaigns[_id];
        require(
            c.status == Status.Funded   ||
            c.status == Status.Growing  ||
            c.status == Status.Harvested, "Wrong stage"
        );
        require(block.timestamp > c.repaymentDeadline, "Deadline not passed");
        c.status = Status.Defaulted;
        farmerProfiles[c.farmer].isBlacklisted   = true;
        farmerProfiles[c.farmer].reputationScore = 0;
        emit CampaignDefaulted(_id, c.farmer);
    }

    // ══════════════════════════════════════════════
    // PLATFORM OWNER
    // ══════════════════════════════════════════════

    function verifyFarmer(address _f) external onlyOwner {
        farmerProfiles[_f].isVerified       = true;
        farmerProfiles[_f].reputationScore += 100;
    }
    function removeBlacklist(address _f) external onlyOwner {
        farmerProfiles[_f].isBlacklisted   = false;
        farmerProfiles[_f].reputationScore = 10;
    }
    function updatePlatformFee(uint256 _fee) external onlyOwner {
        require(_fee <= 500, "Max 5%"); platformFeePercent = _fee;
    }
    function updateInsuranceFee(uint256 _fee) external onlyOwner {
        require(_fee <= 500, "Max 5%"); insurancePoolPercent = _fee;
    }
    function updateTreasury(address _t) external onlyOwner {
        require(_t != address(0), "Invalid"); treasury = _t;
    }
    function updateMinFunding(uint256 _m) external onlyOwner {
        minimumFunding = _m;
    }
    function updateEarlyBonus(uint256 _p) external onlyOwner {
        earlyRepayBonus = _p;
    }

    // ══════════════════════════════════════════════
    // VIEW FUNCTIONS
    // ══════════════════════════════════════════════

    function getCampaign(uint256 _id) external view exists(_id) returns (Campaign memory) {
        return campaigns[_id];
    }

    function getAllCampaigns() external view returns (Campaign[] memory) {
        Campaign[] memory all = new Campaign[](totalCampaigns);
        for (uint256 i = 0; i < totalCampaigns; i++) all[i] = campaigns[i];
        return all;
    }

    function getActiveCampaigns() external view returns (Campaign[] memory) {
        uint256 cnt = 0;
        for (uint256 i = 0; i < totalCampaigns; i++)
            if (campaigns[i].status == Status.Active) cnt++;
        Campaign[] memory res = new Campaign[](cnt);
        uint256 idx = 0;
        for (uint256 i = 0; i < totalCampaigns; i++)
            if (campaigns[i].status == Status.Active) { res[idx] = campaigns[i]; idx++; }
        return res;
    }

    function getCampaignsByCrop(CropType _c) external view returns (Campaign[] memory) {
        uint256 cnt = 0;
        for (uint256 i = 0; i < totalCampaigns; i++)
            if (campaigns[i].cropType == _c) cnt++;
        Campaign[] memory res = new Campaign[](cnt);
        uint256 idx = 0;
        for (uint256 i = 0; i < totalCampaigns; i++)
            if (campaigns[i].cropType == _c) { res[idx] = campaigns[i]; idx++; }
        return res;
    }

    function getCampaignsByState(string calldata _s) external view returns (Campaign[] memory) {
        uint256[] storage ids = campaignsByState[_s];
        Campaign[] memory res = new Campaign[](ids.length);
        for (uint256 i = 0; i < ids.length; i++) res[i] = campaigns[ids[i]];
        return res;
    }

    function getCampaignsByRisk(RiskLevel _r) external view returns (Campaign[] memory) {
        uint256 cnt = 0;
        for (uint256 i = 0; i < totalCampaigns; i++)
            if (campaigns[i].riskLevel == _r) cnt++;
        Campaign[] memory res = new Campaign[](cnt);
        uint256 idx = 0;
        for (uint256 i = 0; i < totalCampaigns; i++)
            if (campaigns[i].riskLevel == _r) { res[idx] = campaigns[i]; idx++; }
        return res;
    }

    function getCoopMembers(uint256 _id) external view exists(_id) returns (CoopMember[] memory) {
        return coopMembers[_id];
    }

    function getFunder(uint256 _id, address _f) external view returns (Funder memory) {
        return funders[_id][_f];
    }

    function getCampaignFunders(uint256 _id) external view exists(_id) returns (address[] memory) {
        return campaignFunders[_id];
    }

    function getDeliveryFunders(uint256 _id) external view exists(_id) returns (address[] memory) {
        return deliveryFunders[_id];
    }

    function getDeliveryAddress(uint256 _id, address _f) external view returns (string memory) {
        return deliveryAddresses[_id][_f];
    }

    function getTrackingInfo(uint256 _id, address _f) external view returns (string memory) {
        return trackingInfoMap[_id][_f];
    }

    function getEstimatedDelivery(uint256 _id, address _f) external view returns (uint256) {
        return estimatedDelivery[_id][_f];
    }

    function getUpdates(uint256 _id) external view exists(_id) returns (HarvestUpdate[] memory) {
        return harvestUpdates[_id];
    }

    function getReviews(uint256 _id) external view exists(_id) returns (Review[] memory) {
        return campaignReviews[_id];
    }

    function getFarmerProfile(address _f) external view returns (FarmerProfile memory) {
        return farmerProfiles[_f];
    }

    function getAvgRating(address _f) external view returns (uint256) {
        FarmerProfile storage fp = farmerProfiles[_f];
        if (fp.totalReviews == 0) return 0;
        return fp.totalRatingPoints / fp.totalReviews;
    }

    function getFarmerCampaigns(address _f) external view returns (uint256[] memory) {
        return farmerCampaigns[_f];
    }

    function getFunderPortfolio(address _f) external view returns (uint256[] memory) {
        return funderPortfolio[_f];
    }

    function getFarmerSupporters(address _f) external view returns (address[] memory) {
        return farmerSupporters[_f];
    }

    function getRecurringSupport(address _farmer, address _funder) external view returns (RecurringSupporter memory) {
        return recurringSupport[_farmer][_funder];
    }

    function getInsuranceClaims(uint256 _id) external view exists(_id) returns (InsuranceClaim[] memory) {
        return insuranceClaims[_id];
    }

    function getProgress(uint256 _id) external view exists(_id) returns (uint256) {
        Campaign storage c = campaigns[_id];
        if (c.goalAmount == 0) return 0;
        return (c.fundedAmount * 100) / c.goalAmount;
    }

    function getDaysToHarvest(uint256 _id) external view exists(_id) returns (uint256) {
        Campaign storage c = campaigns[_id];
        if (block.timestamp >= c.harvestDate) return 0;
        return (c.harvestDate - block.timestamp) / 1 days;
    }

    function isExpired(uint256 _id) external view exists(_id) returns (bool) {
        return block.timestamp > campaigns[_id].fundingDeadline &&
               campaigns[_id].status == Status.Active;
    }

    function canDefault(uint256 _id) external view exists(_id) returns (bool) {
        Campaign storage c = campaigns[_id];
        if (c.status != Status.Funded &&
            c.status != Status.Growing &&
            c.status != Status.Harvested) return false;
        return block.timestamp > c.repaymentDeadline;
    }

    function getExpectedReturn(uint256 _id, uint256 _amt, ReturnType _rt)
        external view exists(_id) returns (uint256) {
        Campaign storage c = campaigns[_id];
        return _calcReturn(_amt, _rt, c.cashLowReturn, c.cashHighReturn);
    }

    function getStats() external view returns (
        uint256 c_, uint256 v_, uint256 f_, uint256 ins_
    ) {
        return (totalCampaigns, totalVolume, totalFunders, insurancePool);
    }

    function getStateStats(string calldata _s) external view returns (
        uint256 total, uint256 active, uint256 completed
    ) {
        uint256[] storage ids = campaignsByState[_s];
        total = ids.length;
        for (uint256 i = 0; i < ids.length; i++) {
            if (campaigns[ids[i]].status == Status.Active)    active++;
            if (campaigns[ids[i]].status == Status.Completed) completed++;
        }
    }
}
