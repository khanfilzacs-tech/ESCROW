// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@chainlink/contracts/src/v0.8/shared/interfaces/AggregatorV3Interface.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

contract SimpleEscrow {
    IERC20 public immutable token;
    AggregatorV3Interface public immutable priceFeed;
    
    mapping(address => uint256) public sellerDeposits;
    mapping(address => uint256) public buyerDeposits;
    mapping(address => bool) public hasActiveDeal;
    mapping(address => bool) public hasActiveDealForBuyer;

    
    struct Deal {
        address seller;      
        bool isActive;       
        bool isConfirmed;    
        address buyer;       
        uint256 tokenAmount; 
        uint256 ethAmount;   
    }
    
    Deal[] public deals;
    
    address[] public availableSellers;
    mapping(address => bool) public isAvailableSeller;

    
    mapping(address => uint256) public sellerTokenAmount;

    
    mapping(address => uint256) public sellerActiveDealsCount;
    mapping(address => uint256) public buyerActiveDealsCount;
    
    error InvalidAddress();
    error ZeroAmount();
    error InvalidDealId();
    error DealNotActive();
    error NotSeller();
    error NotBuyer();
    error InsufficientTokens();
    error TokenTransferFailed();
    error ETHTransferFailed();
    error NoAvailableSeller();

    event TokensDeposited(address indexed seller, uint256 amount);
    event TokensWithdrawn(address indexed seller, uint256 amount);
    event ETHWithdrawn(address indexed buyer, uint256 amount);
    event ETHDeposited(address indexed buyer, uint256 indexed dealId, uint256 ethAmount, uint256 usdValue);
    event DealCompleted(uint256 indexed dealId, address seller, address buyer, uint256 tokenAmount, uint256 ethAmount);
    event DealRedeemed(uint256 indexed dealId, address seller, address buyer, uint256 tokenAmount, uint256 ethAmount);
    event SellerListed(address indexed seller, uint256 tokenAmount);
    
    constructor(address _token, address _priceFeed) {
        token = IERC20(_token);
        priceFeed = AggregatorV3Interface(_priceFeed);
    }
    
    function getEthPrice() public view returns (uint256) {
        (, int256 price,,,) = priceFeed.latestRoundData();
        return uint256(price);
    }

    function depositTokens(uint256 _tokenAmount) external {
        if(_tokenAmount == 0) revert ZeroAmount();
        if(!token.transferFrom(msg.sender, address(this), _tokenAmount)) 
            revert TokenTransferFailed();
        
        unchecked { sellerDeposits[msg.sender] += _tokenAmount; }
        
        if(!isAvailableSeller[msg.sender]) {
            isAvailableSeller[msg.sender] = true;
            availableSellers.push(msg.sender);
        }

        
        unchecked { sellerTokenAmount[msg.sender] += _tokenAmount; }
        
        emit TokensDeposited(msg.sender, _tokenAmount);
        emit SellerListed(msg.sender, sellerTokenAmount[msg.sender]);
    }

    function withdrawTokens(uint256 _amount) external {
        if(_amount == 0) revert ZeroAmount();
        if(sellerDeposits[msg.sender] < _amount) revert InsufficientTokens();

        
        if(sellerActiveDealsCount[msg.sender] > 0) 
            revert("Active deal exists, cannot withdraw");
        
        unchecked { 
            sellerDeposits[msg.sender] -= _amount;
            sellerTokenAmount[msg.sender] -= _amount; 
        }

        if(!token.transfer(msg.sender, _amount)) revert TokenTransferFailed();
        
        if(sellerDeposits[msg.sender] == 0) {
            isAvailableSeller[msg.sender] = false;
        }
        
        emit TokensWithdrawn(msg.sender, _amount);
    }
    
    function depositETH() external payable {
        if(msg.value == 0) revert ZeroAmount();
        
        address seller = getAvailableSeller();
        if(seller == address(0)) revert NoAvailableSeller();
        
        uint256 tokenAmount = sellerTokenAmount[seller];
        uint256 usdValue = (msg.value * getEthPrice()) / 10**8;
        uint256 dealId = deals.length;
        
        deals.push(Deal({
            seller: seller,
            buyer: msg.sender,
            tokenAmount: tokenAmount,
            ethAmount: msg.value,
            isActive: true,
            isConfirmed: false
        }));
        
        isAvailableSeller[seller] = false;
        sellerTokenAmount[seller] = 0;
        
        
        unchecked {
            sellerActiveDealsCount[seller]++;
            buyerActiveDealsCount[msg.sender]++;
        }

        hasActiveDeal[seller] = true;
        hasActiveDealForBuyer[msg.sender] = true;
        
        unchecked { buyerDeposits[msg.sender] += msg.value; }
        emit ETHDeposited(msg.sender, dealId, msg.value, usdValue);
    }
    
    function withdrawETH() external {
        uint256 amount = buyerDeposits[msg.sender];
        if(amount == 0) revert ZeroAmount();

        
        if(buyerActiveDealsCount[msg.sender] > 0) 
            revert("Active deal exists, cannot withdraw");
        
        
        buyerDeposits[msg.sender] = 0;

        (bool success, ) = msg.sender.call{value: amount}("");
        if(!success) revert ETHTransferFailed();
        
        emit ETHWithdrawn(msg.sender, amount);
    }
    
    function confirmDeal(uint256 _dealId) external {
        if(_dealId >= deals.length) revert InvalidDealId();
        Deal storage deal = deals[_dealId];
        if(!deal.isActive) revert DealNotActive();
        if(msg.sender != deal.seller) revert NotSeller();
        
        address buyer = deal.buyer;
        uint256 tokenAmount = deal.tokenAmount;
        uint256 ethAmount = deal.ethAmount;
        
        
        deal.isActive = false;
        deal.isConfirmed = true;

        
        unchecked {
            sellerActiveDealsCount[msg.sender]--;
            buyerActiveDealsCount[buyer]--;
        }

        
        if(sellerActiveDealsCount[msg.sender] == 0) {
            hasActiveDeal[msg.sender] = false;
        }
        if(buyerActiveDealsCount[buyer] == 0) {
            hasActiveDealForBuyer[buyer] = false;
        }
        
        unchecked {
            sellerDeposits[msg.sender] -= tokenAmount;
            buyerDeposits[buyer] -= ethAmount;
        }
        
        if(!token.transfer(buyer, tokenAmount)) revert TokenTransferFailed();
        (bool success, ) = msg.sender.call{value: ethAmount}("");
        if(!success) revert ETHTransferFailed();
        
        emit DealCompleted(_dealId, msg.sender, buyer, tokenAmount, ethAmount);
    }
    
    function redeem(uint256 _dealId) external {
        if(_dealId >= deals.length) revert InvalidDealId();
        Deal storage deal = deals[_dealId];
        if(!deal.isActive) revert DealNotActive();
        if(msg.sender != deal.buyer) revert NotBuyer();
        
        address seller = deal.seller;
        uint256 tokenAmount = deal.tokenAmount;
        uint256 ethAmount = deal.ethAmount;
        
    
        if(!deal.isConfirmed) {
            
            deal.isActive = false;
            deal.ethAmount = 0;

            
            unchecked {
                sellerActiveDealsCount[seller]--;
                buyerActiveDealsCount[msg.sender]--;
            }

            if(sellerActiveDealsCount[seller] == 0) {
                hasActiveDeal[seller] = false;
                
                if(sellerDeposits[seller] > 0) {
                    isAvailableSeller[seller] = true;
                    sellerTokenAmount[seller] = sellerDeposits[seller];
                }
            }
            if(buyerActiveDealsCount[msg.sender] == 0) {
                hasActiveDealForBuyer[msg.sender] = false;
            }

            unchecked { buyerDeposits[msg.sender] -= ethAmount; }

            (bool success, ) = msg.sender.call{value: ethAmount}("");
            if(!success) revert ETHTransferFailed();

            emit DealRedeemed(_dealId, seller, msg.sender, 0, ethAmount);

        
        } else {
            deal.isActive = false;

            unchecked { sellerDeposits[seller] += tokenAmount; }

            
            if(!isAvailableSeller[seller]) {
                isAvailableSeller[seller] = true;
                unchecked { 
                    sellerTokenAmount[seller] += tokenAmount; 
                }
            }

            if(!token.transferFrom(msg.sender, seller, tokenAmount)) 
                revert TokenTransferFailed();

            emit DealRedeemed(_dealId, seller, msg.sender, tokenAmount, 0);
        }
    }
    function getAvailableSeller() internal view returns (address) {
        for(uint256 i = 0; i < availableSellers.length; i++) {
            if(isAvailableSeller[availableSellers[i]]) {
                return availableSellers[i];
            }
        }
        return address(0);
    }
    
    function getSellerDeposit(address _seller) external view returns (uint256) {
        return sellerDeposits[_seller];
    }
    
    function getDeal(uint256 _dealId) external view returns (
        address seller,
        address buyer,
        uint256 tokenAmount,
        uint256 ethAmount,
        bool isActive,
        bool isConfirmed
    ) {
        if(_dealId >= deals.length) revert InvalidDealId();
        Deal storage deal = deals[_dealId];
        return (
            deal.seller,
            deal.buyer,
            deal.tokenAmount,
            deal.ethAmount,
            deal.isActive,
            deal.isConfirmed
        );
    }
    
    function getETHBalance() external view returns (uint256) {
        return address(this).balance;
    }
    
    function getHasActiveDeal(address _seller) external view returns (bool) {
        return hasActiveDeal[_seller];
    }
    
    function getHasActiveDealForBuyer(address _buyer) external view returns (bool) {
        return hasActiveDealForBuyer[_buyer];
    }
    
    function getAvailableSellersCount() external view returns (uint256) {
        return availableSellers.length;
    }

    
    function getSellerActiveDealsCount(address _seller) external view returns (uint256) {
        return sellerActiveDealsCount[_seller];
    }

    function getBuyerActiveDealsCount(address _buyer) external view returns (uint256) {
        return buyerActiveDealsCount[_buyer];
    }
}